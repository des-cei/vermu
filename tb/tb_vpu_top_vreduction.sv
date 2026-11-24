// Copyright 2026 CEIMM-UPM
// Solderpad Hardware License, Version 2.1, see LICENSE.md for details.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Ane Corral (ane.corral@upm.es)

`timescale 1ns/1ps

`ifndef VPU_VRF_BYTE
  `define VPU_VRF_BYTE
`endif

module tb_vpu_top_vreduction;

    import cvxif_types_pkg::*;
    import obi_pkg::*;
    import vpu_pkg::*;
    import tb_vpu_pkg::*;

    //----------------------------------------------------------------------
    // Configuration  (match your VPU build)
    //----------------------------------------------------------------------
    localparam int unsigned VLEN          = VPU_VLEN;   
    localparam int unsigned ELEN          = 32;         
    localparam int unsigned NUM_PORTS     = VPU_N_IPU;  
    localparam int unsigned OBI_DATA_W    = 32;
    localparam bit          VTA           = 1'b1;       
    localparam bit          VMA           = 1'b1;
    localparam hartid_t     HARTID        = 1;

    localparam bit          CHECK_TAIL    = 1'b1;       
    localparam bit          TEST_VL0      = 1'b1;       
    localparam bit          VERBOSE_PASS  = 1'b0;
    localparam bit          TEST_WIDENING = 1'b1;       // vwredsum[u].vs
    localparam bit          TEST_MASKED   = 1'b0;       // vm = 0 cases (needs v0 in the SLDU)
    localparam int unsigned RAND_SEED     = 32'hC0FFEE;

    // Stress knobs for the memory model
    localparam int unsigned GNT_STALL_PCT = 0;     
    localparam int unsigned RSP_LATENCY   = 1;     
    localparam int unsigned RSP_EXTRA_MAX = 0;     

    // Memory map used by the tests
    localparam logic [31:0] OLD_BASE  = 32'h0000_1000;   
    localparam logic [31:0] SRC1_BASE = 32'h0000_2000;   
    localparam logic [31:0] SRC2_BASE = 32'h0000_3000;   
    localparam logic [31:0] DST_BASE  = 32'h0000_4000;
    localparam logic [31:0] V0_BASE   = 32'h0000_5000;   // mask image for vm = 0
    localparam logic [7:0]  SENTINEL  = 8'hAA;

    localparam int LMUL_LOG2_MIN = -2;   // vpu_pkg::lmul_e has no 1/8

    // Registers (vs2 group aligned for any LMUL up to 8)
    localparam int VD_REG  = 8;
    localparam int VS1_REG = 4;
    localparam int VS2_REG = 16;    

    // vs2 data patterns
    typedef enum int { PAT_INCR, PAT_RAND } pattern_e;

    // v0 patterns for vm = 0 (bits 0..vl-1; bits >= vl are set to 1 and must be ignored)
    typedef enum int { MSK_ALT, MSK_RAND, MSK_ZEROS, MSK_LAST } mask_pat_e;

    `include "tb_vpu_common.svh"
    `ifdef VPU_VRF_BYTE
        localparam int VRF_FRAG_W = VPU_N_IPU * ELEN;

        function automatic logic [7:0] vrf_byte(input int vreg_i, input int byte_i);
            logic [VRF_FRAG_W-1:0] frag;
            frag = dut.i_vregfile.vreg[vreg_i][(byte_i * 8) / VRF_FRAG_W];
            return frag[((byte_i * 8) % VRF_FRAG_W) +: 8];
        endfunction

        function automatic logic [31:0] vrf_elem(input int base_reg, input int idx, input int sew);
            logic [31:0] v = '0;
            for (int b = 0; b < sew / 8; b++) begin
                int n = idx * (sew / 8) + b;                              
                v[8*b +: 8] = vrf_byte(base_reg + n / (VLEN / 8), n % (VLEN / 8));
            end
            return v;
        endfunction
    `endif

    //----------------------------------------------------------------------
    // Test point
    //----------------------------------------------------------------------
    typedef struct {
        rvv_instr_pkg::vec_instr_e instr;      // VRED*_VS
        int          sew;
        int          lmul_log2;
        int          avl;
        int          vd;
        int          vs1;
        int          vs2;
        pattern_e    pat;                     
        logic [31:0] acc;                     
    } red_case_t;

    function automatic string lmul_str(input int lmul_log2);
        return (lmul_log2 >= 0) ? $sformatf("%0d", 1 << lmul_log2)
                                : $sformatf("1/%0d", 1 << -lmul_log2);
    endfunction

    function automatic string red_name(input rvv_instr_pkg::vec_instr_e instr);
        case (instr)
            rvv_instr_pkg::VREDSUM_VS:  return "vredsum.vs";
            rvv_instr_pkg::VREDAND_VS:  return "vredand.vs";
            rvv_instr_pkg::VREDOR_VS:   return "vredor.vs";
            rvv_instr_pkg::VREDXOR_VS:  return "vredxor.vs";
            rvv_instr_pkg::VREDMINU_VS: return "vredminu.vs";
            rvv_instr_pkg::VREDMIN_VS:  return "vredmin.vs";
            rvv_instr_pkg::VREDMAXU_VS: return "vredmaxu.vs";
            rvv_instr_pkg::VREDMAX_VS:  return "vredmax.vs";
            rvv_instr_pkg::VWREDSUMU_VS: return "vwredsumu.vs";
            rvv_instr_pkg::VWREDSUM_VS:  return "vwredsum.vs";
            default:                    return instr.name();
        endcase
    endfunction

    // Widening reduction: vd/vs1 are 2*SEW (EMUL=1), vs2 is SEW
    function automatic bit is_wred(input rvv_instr_pkg::vec_instr_e instr);
        return instr inside {rvv_instr_pkg::VWREDSUMU_VS, rvv_instr_pkg::VWREDSUM_VS};
    endfunction

    function automatic void write_elem(input logic [31:0] base, input int idx, input int sew,
                                       input logic [31:0] val);
        for (int b = 0; b < sew / 8; b++)
            mem.write8(base + idx * (sew / 8) + b, val[8*b +: 8]);
    endfunction

    function automatic logic [VLEN-1:0] build_mask(input mask_pat_e pat, input int vl);
        logic [VLEN-1:0] m = '1;                  // body elements >= vl: must be ignored
        for (int i = 0; i < vl; i++)
            case (pat)
                MSK_ALT:  m[i] = i[0];            // Odd elements on
                MSK_ZEROS: m[i] = 1'b0;           // vm = 0, every element inactive: vd[0] = vs1[0]
                MSK_LAST: m[i] = (i == vl - 1);   // only the element in the last fragment
                default:  m[i] = 1'($urandom);
            endcase
        return m;
    endfunction

    // Whole-register load of a mask image (SEW = 8, LMUL = 1, vl = VLEN/8)
    task automatic load_mask(input int vreg, input logic [31:0] base, input logic [VLEN-1:0] m,
                             input string tag);
        bit accepted;
        for (int b = 0; b < VLEN / 8; b++) mem.write8(base + b, m[8*b +: 8]);
        configure_vtype(8, 0, AVL_MAX, VLEN / 8);
        issue_instr(vtb_vle(8, 5'(vreg), X_ADDR), base, 1'b1, {"load mask: ", tag}, accepted);
    endtask

    // vm = 0: inactive vs2 elements are excluded; vd[0] is written regardless of the mask
    // (a reduction's scalar result is not subject to vma), so the result must not depend on vma
    task automatic run_red_case(input red_case_t c, input bit vm = 1'b1, input bit vma = VMA,
                                input mask_pat_e mpat = MSK_ALT);
        int lmul_x8    = vtb_lmul_x8(c.lmul_log2);
        bit wide       = is_wred(c.instr);
        int dsew       = wide ? 2 * c.sew : c.sew;             // EEW of vd / vs1
        bit vs2_ok     = vtb_vreg_aligned(c.vs2, lmul_x8);
        bit sew_ok     = !(wide && c.sew == 32);               // 2*SEW > ELEN: reserved
        bit legal      = vs2_ok && sew_ok;
        int vlmax      = vtb_vlmax(VLEN, c.sew, c.lmul_log2);
        int vlmax1     = VLEN / dsew;
        int exp_vl     = vtb_expected_vl(c.avl, vlmax);
        int grp_bytes  = vlmax  * c.sew / 8;
        int reg_bytes  = VLEN / 8;
        bit same_reg   = (c.vd == c.vs1);
        bit vd_is_v0   = !vm && (c.vd == 0);                   // legal: scalar result
        logic [31:0] old_base = vd_is_v0 ? V0_BASE : same_reg ? SRC1_BASE : OLD_BASE;
        logic [31:0] acc      = vtb_trunc(c.acc, dsew);
        logic [31:0] exp0, all_ones;
        logic [VLEN-1:0] v0   = '1;
        bit          accepted;
        string       tag;

        all_ones = vtb_trunc('1, dsew);
        // $display("all ones = %0h", all_ones);

        tag = $sformatf("%s v%0d,v%0d,v%0d%s SEW=%0d LMUL=%s avl=%0d vl=%0d pat=%s acc=%0h",
                        red_name(c.instr), c.vd, c.vs2, c.vs1,
                        vm ? "" : $sformatf(",v0.t vma=%0d mask=%s", vma, mpat.name()),
                        c.sew, lmul_str(c.lmul_log2), c.avl, exp_vl, c.pat.name(), acc);

        case_errors = 0;
        case_count++;

        //  memory setup
        mem.clear_mem();
        mem.fill_incr(OLD_BASE,  reg_bytes, 8'h40);          // OLD[i]  = 0x40 + i
        mem.fill_incr(SRC1_BASE, reg_bytes, 8'h60);          // vs1[i>0] must be ignored
        write_elem(SRC1_BASE, 0, dsew, acc);                 // vs1[0]  = accumulator
        case (c.pat)
            PAT_INCR: mem.fill_incr(SRC2_BASE, grp_bytes, 8'h01);
            default:  for (int b = 0; b < grp_bytes; b++) mem.write8(SRC2_BASE + b, 8'($urandom));
        endcase
        mem.fill(DST_BASE, reg_bytes + 16, SENTINEL);
        if (!vm) v0 = build_mask(mpat, exp_vl);

        if (legal) begin
            if (!vm) load_mask(0, V0_BASE, v0, tag);           // also the old vd when vd = v0
            configure_vtype(dsew, 0, AVL_MAX, vlmax1);
            if (!same_reg && !vd_is_v0)
                issue_instr(vtb_vle(dsew, 5'(c.vd), X_ADDR), OLD_BASE, 1'b1,
                            {"preload vd: ", tag}, accepted);
            issue_instr(vtb_vle(dsew, 5'(c.vs1), X_ADDR), SRC1_BASE, 1'b1,
                        {"preload vs1: ", tag}, accepted);
            configure_vtype(c.sew, c.lmul_log2, AVL_MAX, vlmax);
            issue_instr(vtb_vle(c.sew, 5'(c.vs2), X_ADDR), SRC2_BASE, 1'b1,
                        {"preload vs2: ", tag}, accepted);
        end

        // reference result
        exp0 = acc;
        for (int i = 0; i < exp_vl; i++)
            if (vm || v0[i])
                exp0 = wide ? vtb_wred_step(c.instr, exp0, read_elem(SRC2_BASE, i, c.sew), c.sew)
                            : vtb_red_step (c.instr, exp0, read_elem(SRC2_BASE, i, c.sew), c.sew);

        configure_vtype(c.sew, c.lmul_log2, c.avl, exp_vl, VTA, vma);
        mem.clear_log();
        issue_instr(vtb_enc_red(c.instr, 5'(c.vd), 5'(c.vs2), 5'(c.vs1), vm), '0, legal, tag,
                    accepted);

        if (legal && accepted) begin
            check(mem.access_log.size() == 0, {"reduction touched the bus: ", tag});

        `ifndef VPU_VRF_BYTE
            configure_vtype(dsew, 0, AVL_MAX, vlmax1);
            issue_instr(vtb_vse(dsew, 5'(c.vd), X_ADDR), DST_BASE, 1'b1,
                        {"dump vd: ", tag}, accepted);
        `endif
            for (int i = 0; i < vlmax1; i++) begin
        `ifdef VPU_VRF_BYTE
                logic [31:0] got = vrf_elem(c.vd, i, dsew);
        `else
                logic [31:0] got = read_elem(DST_BASE, i, dsew);
        `endif
                logic [31:0] old = read_elem(old_base, i, dsew);
                if (i == 0) begin
                    logic [31:0] exp = (exp_vl > 0) ? exp0 : old;
                    if (got !== exp) begin
                        fail($sformatf("%s: vd[0] = %0h, expected %0h%s", tag, got, exp,
                                       (exp_vl > 0) ? "" : " (vl=0: unchanged)"));
                        $stop;
                    end
                end else if (CHECK_TAIL) begin
                    if (!(got === old || (VTA && got === all_ones))) begin
                        fail($sformatf("%s: tail element %0d = %0h, expected %0h%s",
                                        tag, i, got, old, VTA ? " or all ones" : ""));
                        $stop;
                    end
                end
            end
        end else if (!legal && !accepted) begin
            check(mem.access_log.size() == 0, {"rejected reduction touched the bus: ", tag});
        end

        if (case_errors) case_failed++;
        if (case_errors || VERBOSE_PASS)
            $display("[%0t] %s  %s  [%s]", $time, case_errors ? "FAIL" : "PASS", tag,
                     legal ? "legal" : (!sew_ok ? "illegal: 2*SEW > ELEN" : "illegal: vs2 misaligned"));
    endtask

    //----------------------------------------------------------------------
    // Test sequence
    //----------------------------------------------------------------------
    // rvv_instr_pkg::vec_instr_e instrs [1] = '{rvv_instr_pkg::VREDSUM_VS};
    // Widening ones last, so the single-width results come first
    rvv_instr_pkg::vec_instr_e instrs [10] = '{rvv_instr_pkg::VREDSUM_VS,  rvv_instr_pkg::VREDAND_VS,
                                              rvv_instr_pkg::VREDOR_VS,   rvv_instr_pkg::VREDXOR_VS,
                                              rvv_instr_pkg::VREDMINU_VS, rvv_instr_pkg::VREDMIN_VS,
                                              rvv_instr_pkg::VREDMAXU_VS, rvv_instr_pkg::VREDMAX_VS,
                                              rvv_instr_pkg::VWREDSUMU_VS, rvv_instr_pkg::VWREDSUM_VS};
    // int          sews     [1] = '{16};
    int          sews     [3] = '{8, 16, 32};
    pattern_e    pats     [2] = '{PAT_INCR, PAT_RAND};
    logic [31:0] accs     [4] = '{32'h0000_0000, 32'h1234_5678, 32'hFFFF_FFFF, 32'h8000_8080};
    bit          vmas     [2] = '{1'b0, 1'b1};
    mask_pat_e   mpats    [4] = '{MSK_ALT, MSK_RAND, MSK_ZEROS, MSK_LAST};

    initial begin
        red_case_t c;
        int        vlmax, regs;
        int        avls [4];
        int        mavls [3];

        void'($urandom(RAND_SEED));
        do_reset();
        init_vregs();

        // foreach (instrs[n]) foreach (sews[s]) for (int l = LMUL_LOG2_MIN; l <= 3; l++) begin
        foreach (instrs[n]) foreach (sews[s]) for (int l = 0; l <= 0; l++) begin
            if (!vtb_vtype_legal(sews[s], l, ELEN)) continue;
            if (is_wred(instrs[n]) && !TEST_WIDENING) continue;

            vlmax = vtb_vlmax(VLEN, sews[s], l);
            regs  = vtb_emul_regs(vtb_lmul_x8(l));

            // Negative test: widening reduction at SEW = 32 (2*SEW > ELEN) must be REJECTED
            if (is_wred(instrs[n]) && sews[s] == 32) begin
                c = '{instr    : instrs[n],
                      sew      : sews[s],
                      lmul_log2: l,
                      avl      : vlmax,
                      vd       : VD_REG,
                      vs1      : VS1_REG,
                      vs2      : VS2_REG,
                      pat      : PAT_INCR,
                      acc      : 32'h1};
                run_red_case(c);
                continue;
            end
            avls  = '{0, 1, vlmax / 2 + 1, vlmax};   

            foreach (avls[a]) begin
                if (avls[a] == 0 && !TEST_VL0) continue;

                foreach (pats[p]) foreach (accs[k]) begin
                    c = '{instr    : instrs[n],
                          sew      : sews[s],
                          lmul_log2: l,
                          avl      : avls[a],
                          vd       : VD_REG,
                          vs1      : VS1_REG,
                          vs2      : VS2_REG,
                          pat      : pats[p],
                          acc      : accs[k]};
                    run_red_case(c);
                end

                c = '{instr    : instrs[n],
                      sew      : sews[s],
                      lmul_log2: l,
                      avl      : avls[a],
                      vd       : VD_REG,
                      vs1      : VD_REG,
                      vs2      : VS2_REG,
                      pat      : PAT_RAND,
                      acc      : 32'h0BAD_F00D};
                run_red_case(c);
            end

            // Masked (vm = 0), under both mask policies: same expected result for vma = 0 / 1
            mavls = '{0, vlmax / 2 + 1, vlmax};
            if (TEST_MASKED) foreach (vmas[m]) begin
                foreach (mpats[q]) foreach (mavls[a]) begin
                    if (mavls[a] == 0 && !TEST_VL0) continue;
                    c = '{instr    : instrs[n],
                          sew      : sews[s],
                          lmul_log2: l,
                          avl      : mavls[a],
                          vd       : VD_REG,
                          vs1      : VS1_REG,
                          vs2      : VS2_REG,
                          pat      : PAT_RAND,
                          acc      : 32'h1234_5678};
                    run_red_case(c, 1'b0, vmas[m], mpats[q]);
                end

                // vd = v0 is legal for a masked reduction (the scalar result is the exception
                // to the vd/v0 overlap rule); vd[1..] are tail over the mask image
                c = '{instr    : instrs[n],
                      sew      : sews[s],
                      lmul_log2: l,
                      avl      : vlmax,
                      vd       : 0,
                      vs1      : VS1_REG,
                      vs2      : VS2_REG,
                      pat      : PAT_RAND,
                      acc      : 32'h0BAD_F00D};
                run_red_case(c, 1'b0, vmas[m], MSK_RAND);
            end

            if (regs > 1) begin
                // vd / vs1 are EMUL=1: odd registers must be ACCEPTED even with LMUL > 1
                c = '{instr    : instrs[n],
                      sew      : sews[s],
                      lmul_log2: l,
                      avl      : vlmax,
                      vd       : VD_REG + 1,
                      vs1      : VS1_REG + 1,
                      vs2      : VS2_REG,
                      pat      : PAT_INCR,
                      acc      : 32'h1};
                run_red_case(c);

                // Negative test: vs2 not aligned to the register group
                c.vd  = VD_REG;
                c.vs1 = VS1_REG;
                c.vs2 = VS2_REG + 1;
                run_red_case(c);
            end
        end

        // Summary
        repeat (5) @(posedge clk_i);
        $display("--------------------------------------------------------------");
        $display("tb_vpu_top_vreduction: %0d cases, %0d failed, %0d errors",
                 case_count, case_failed, error_count);
        if (error_count == 0) $display("PASS");
        else                  $fatal(1, "FAIL");
        $finish;
    end

endmodule
