// Copyright 2026 CEIMM-UPM
// Solderpad Hardware License, Version 2.1, see LICENSE.md for details.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Ane Corral (ane.corral@upm.es)

// vcpop.m / vfirst.m  
// viota.m / vid.v     

`timescale 1ns/1ps

module tb_vpu_top_vmask_count;

    import cvxif_types_pkg::*;
    import obi_pkg::*;
    import vpu_pkg::*;
    import rvv_instr_pkg::*;
    import tb_vpu_pkg::*;

     localparam int unsigned VLEN          = VPU_VLEN;
    localparam int unsigned ELEN          = 32;
    localparam int unsigned NUM_PORTS     = VPU_N_IPU;
    localparam int unsigned OBI_DATA_W    = 32;
    localparam bit          VTA           = 1'b1;
    localparam bit          VMA           = 1'b1;
    localparam hartid_t     HARTID        = 1;

    localparam bit          CHECK_TAIL    = 1'b1;
    localparam bit          TEST_VL0      = 1'b1;
    localparam bit          TEST_MASKED   = 1'b1;       // vm = 0 forms (v0.t)
    localparam bit          TEST_PART1    = 1'b1;       // vcpop.m / vfirst.m
    localparam bit          TEST_PART2    = 1'b1;       // viota.m / vid.v
    localparam bit          TEST_REJECT   = 1'b1;       // reserved encodings
    localparam bit          VERBOSE_PASS  = 1'b0;
    localparam int unsigned RAND_SEED     = 32'hC0FFEE;
    localparam int          LMUL_LOG2_MIN = -2;         // vpu_pkg::lmul_e has no 1/8

    // Stress knobs for the memory model
    localparam int unsigned GNT_STALL_PCT = 0;
    localparam int unsigned RSP_LATENCY   = 1;
    localparam int unsigned RSP_EXTRA_MAX = 0;

    // Memory map used by the tests
    localparam logic [31:0] V0_BASE   = 32'h0000_1000;   // v0 mask image
    localparam logic [31:0] SRC_BASE  = 32'h0000_2000;   // vs2 mask image
    localparam logic [31:0] OLD_BASE  = 32'h0000_3000;   // old vd group
    localparam logic [31:0] DST_BASE  = 32'h0000_5000;   // vd dump
    localparam logic [7:0]  SENTINEL  = 8'hAA;


    localparam int          VD_REG    = 8;  // Aligned
    localparam int          VS2_REG   = 1;  // Odd
    localparam logic [4:0]  X_DST     = 5'd5;

    // Mask patterns, for the elements below vl.
    typedef enum int { PAT_ZERO, PAT_ONES, PAT_FIRST, PAT_MID, PAT_LAST, PAT_ALT, PAT_RAND } pattern_e;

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
    // Helpers
    //----------------------------------------------------------------------
    function automatic string lmul_str(input int lmul_log2);
        return (lmul_log2 >= 0) ? $sformatf("%0d", 1 << lmul_log2)
                                : $sformatf("1/%0d", 1 << -lmul_log2);
    endfunction

    function automatic string mu_name(input rvv_instr_pkg::vec_instr_e instr);
        case (instr)
            rvv_instr_pkg::VCPOP_M:  return "vcpop.m";
            rvv_instr_pkg::VFIRST_M: return "vfirst.m";
            rvv_instr_pkg::VIOTA_M:  return "viota.m";
            rvv_instr_pkg::VID_V:    return "vid.v";
            default:                 return instr.name();
        endcase
    endfunction

    function automatic logic [VLEN-1:0] build_mask(input pattern_e pat, input int vl);
        logic [VLEN-1:0] m = '1;                           // bits >= vl stay 1
        for (int i = 0; i < vl; i++) begin
            case (pat)
                PAT_ZERO:  m[i] = 1'b0;
                PAT_ONES:  m[i] = 1'b1;
                PAT_FIRST: m[i] = (i == 0);
                PAT_MID:   m[i] = (i == vl / 2);
                PAT_LAST:  m[i] = (i == vl - 1);
                PAT_ALT:   m[i] = i[0];                    
                default:   m[i] = 1'($urandom);
            endcase
        end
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

    task automatic end_case(input string tag);
        if (case_errors != 0) case_failed++;
        if (case_errors != 0 || VERBOSE_PASS)
            $display("[%0t] %s  %s", $time, (case_errors != 0) ? "FAIL" : "PASS", tag);
    endtask

    //----------------------------------------------------------------------
    // Part 1: vcpop.m / vfirst.m (mask -> x[rd])
    //----------------------------------------------------------------------
    task automatic run_scalar(input rvv_instr_pkg::vec_instr_e instr, input int sew,
                              input int lmul_log2, input int avl, input int vs2, input bit vm,
                              input pattern_e pat, input pattern_e v0_pat);
        int              vlmax  = vtb_vlmax(VLEN, sew, lmul_log2);
        int              exp_vl = vtb_expected_vl(avl, vlmax);
        logic [VLEN-1:0] src, v0;
        logic [31:0]     exp;
        x_result_t       res;
        bit              accepted;
        string           tag;

        tag = $sformatf("%s x%0d,v%0d%s SEW=%0d LMUL=%s vl=%0d pat=%s%s", mu_name(instr), X_DST,
                        vs2, vm ? "" : ",v0.t", sew, lmul_str(lmul_log2), exp_vl, pat.name(),
                        vm ? "" : $sformatf(" v0=%s", v0_pat.name()));
        case_errors = 0;
        case_count++;

        mem.clear_mem();
        src = build_mask(pat, exp_vl);
        v0  = build_mask(v0_pat, exp_vl);
        if (!vm && vs2 != 0) load_mask(0, V0_BASE, v0, tag);
        load_mask(vs2, SRC_BASE, src, tag);
        if (!vm && vs2 == 0) v0 = src;                      // vcpop.m v0, v0.t

        exp = (instr == rvv_instr_pkg::VCPOP_M) ? vtb_mask_cpop (src, v0, vm, exp_vl)
                                                : vtb_mask_first(src, v0, vm, exp_vl);

        configure_vtype(sew, lmul_log2, avl, exp_vl);
        mem.clear_log();
        issue_instr_res(vtb_enc_munary(instr, X_DST, 5'(vs2), vm), 0, 1'b1, tag, accepted, res);

        if (accepted) begin
            check(mem.access_log.size() == 0, {"touched the bus: ", tag});
            check(32'(res.data) === exp,
                  $sformatf("%s: x[rd] = %0h (%0d), expected %0h (%0d)", tag,
                            32'(res.data), $signed(32'(res.data)), exp, $signed(exp)));
            check(res.rd === X_DST,
                  $sformatf("%s: result rd = %0d, expected %0d", tag, res.rd, X_DST));
            check(res.we != '0, {tag, ": result does not write back (we=0)"});
        end

        end_case(tag);
    endtask

    //----------------------------------------------------------------------
    // Part 2: viota.m / vid.v (mask -> SEW vector, EMUL = LMUL)
    //----------------------------------------------------------------------
    task automatic run_vec(input rvv_instr_pkg::vec_instr_e instr, input int sew,
                           input int lmul_log2, input int avl, input bit vm,
                           input pattern_e pat, input pattern_e v0_pat);
        int              vlmax     = vtb_vlmax(VLEN, sew, lmul_log2);
        int              exp_vl    = vtb_expected_vl(avl, vlmax);
        int              grp_bytes = vlmax * sew / 8;
        bit              is_iota   = (instr == rvv_instr_pkg::VIOTA_M);
        logic [31:0]     all_ones  = vtb_trunc('1, sew);
        logic [VLEN-1:0] src, v0;
        bit              accepted;
        string           tag;

        tag = $sformatf("%s v%0d%s%s SEW=%0d LMUL=%s avl=%0d vl=%0d%s%s", mu_name(instr), VD_REG,
                        is_iota ? $sformatf(",v%0d", VS2_REG) : "", vm ? "" : ",v0.t",
                        sew, lmul_str(lmul_log2), avl, exp_vl,
                        is_iota ? $sformatf(" pat=%s", pat.name()) : "",
                        vm ? "" : $sformatf(" v0=%s", v0_pat.name()));
        case_errors = 0;
        case_count++;

        mem.clear_mem();
        mem.fill_incr(OLD_BASE, grp_bytes, 8'h40);           // OLD[i] = 0x40 + i
        mem.fill(DST_BASE, grp_bytes + 16, SENTINEL);
        src = build_mask(pat, exp_vl);
        v0  = build_mask(v0_pat, exp_vl);
        if (!vm)     load_mask(0, V0_BASE, v0, tag);
        if (is_iota) load_mask(VS2_REG, SRC_BASE, src, tag);

        // old content into the vd group
        configure_vtype(sew, lmul_log2, AVL_MAX, vlmax);
        issue_instr(vtb_vle(sew, 5'(VD_REG), X_ADDR), OLD_BASE, 1'b1, {"preload vd: ", tag}, accepted);

        // the instruction under test
        configure_vtype(sew, lmul_log2, avl, exp_vl);
        mem.clear_log();
        issue_instr(vtb_enc_munary(instr, 5'(VD_REG), is_iota ? 5'(VS2_REG) : 5'd0, vm), 0,
                    1'b1, tag, accepted);
        if (!accepted) begin
            end_case(tag);
            return;
        end
        check(mem.access_log.size() == 0, {"touched the bus: ", tag});

    `ifndef VPU_VRF_BYTE
        configure_vtype(sew, lmul_log2, AVL_MAX, vlmax);
        issue_instr(vtb_vse(sew, 5'(VD_REG), X_ADDR), DST_BASE, 1'b1, {"dump vd: ", tag}, accepted);
    `endif

        for (int i = 0; i < vlmax; i++) begin
        `ifdef VPU_VRF_BYTE
            logic [31:0] got = vrf_elem(VD_REG, i, sew);
        `else
            logic [31:0] got = read_elem(DST_BASE, i, sew);
        `endif
            logic [31:0] old = read_elem(OLD_BASE, i, sew);

            if (i < exp_vl && vtb_mask_active(v0, vm, i)) begin
                logic [31:0] exp = is_iota ? vtb_iota_elem(src, v0, vm, i, sew)
                                           : vtb_trunc(32'(i), sew);
                if (got !== exp)
                    fail($sformatf("%s: vd[%0d] = %0h, expected %0h", tag, i, got, exp));
            end else if (i < exp_vl) begin
                // inactive element: undisturbed, or all ones if mask-agnostic
                if (!(got === old || (VMA && got === all_ones)))
                    fail($sformatf("%s: inactive element %0d = %0h, expected %0h%s",
                                   tag, i, got, old, VMA ? " or all ones" : ""));
            end else if (exp_vl == 0) begin
                // vl = 0: nothing may change, tail included
                if (got !== old)
                    fail($sformatf("%s: element %0d changed with vl=0: %0h, expected %0h",
                                   tag, i, got, old));
            end else if (CHECK_TAIL) begin
                if (!(got === old || (VTA && got === all_ones)))
                    fail($sformatf("%s: tail element %0d = %0h, expected %0h%s",
                                   tag, i, got, old, VTA ? " or all ones" : ""));
            end
        end

        end_case(tag);
    endtask

    //----------------------------------------------------------------------
    // Part 3: reserved encodings, must be REJECTED without bus traffic
    //----------------------------------------------------------------------
    task automatic run_reject(input rvv_instr_pkg::vec_instr_e instr, input int sew,
                              input int lmul_log2, input int vd, input int vs2, input bit vm,
                              input string why);
        int    vlmax = vtb_vlmax(VLEN, sew, lmul_log2);
        bit    accepted;
        string tag;

        tag = $sformatf("%s v%0d,v%0d%s SEW=%0d LMUL=%s [%s]", mu_name(instr), vd, vs2,
                        vm ? "" : ",v0.t", sew, lmul_str(lmul_log2), why);
        case_errors = 0;
        case_count++;

        configure_vtype(sew, lmul_log2, AVL_MAX, vlmax);
        mem.clear_log();
        issue_instr(vtb_enc_munary(instr, 5'(vd), 5'(vs2), vm), 0, 1'b0, tag, accepted);
        check(mem.access_log.size() == 0, {"rejected instruction touched the bus: ", tag});

        end_case(tag);
    endtask

    //----------------------------------------------------------------------
    // Test sequence
    //----------------------------------------------------------------------
    rvv_instr_pkg::vec_instr_e scalar_instrs [2] = '{rvv_instr_pkg::VCPOP_M, rvv_instr_pkg::VFIRST_M};

    int       sews    [3] = '{8, 16, 32};
    pattern_e pats    [7] = '{PAT_ZERO, PAT_ONES, PAT_FIRST, PAT_MID, PAT_LAST, PAT_ALT, PAT_RAND};
    pattern_e v0_pats [2] = '{PAT_ALT, PAT_RAND};

    initial begin
        int vlmax, regs;
        int avls [4];

        void'($urandom(RAND_SEED));
        do_reset();
        init_vregs();

        foreach (sews[s]) for (int l = LMUL_LOG2_MIN; l <= 3; l++) begin
            if (!vtb_vtype_legal(sews[s], l, ELEN)) continue;

            vlmax = vtb_vlmax(VLEN, sews[s], l);
            regs  = vtb_emul_regs(vtb_lmul_x8(l));
            avls  = '{0, 1, vlmax / 2 + 1, vlmax};

            foreach (avls[a]) begin
                if (avls[a] == 0 && !TEST_VL0) continue;

                // ---- Part 1: vcpop.m / vfirst.m (vs2 odd: legal at any LMUL)
                if (TEST_PART1) foreach (scalar_instrs[n]) begin
                    foreach (pats[p])
                        run_scalar(scalar_instrs[n], sews[s], l, avls[a], VS2_REG, 1'b1, pats[p], PAT_ZERO);
                    if (TEST_MASKED) begin
                        foreach (v0_pats[k]) foreach (pats[p])
                            run_scalar(scalar_instrs[n], sews[s], l, avls[a], VS2_REG, 1'b0, pats[p], v0_pats[k]);
                        // the mask register as source: counts v0 & v0
                        run_scalar(scalar_instrs[n], sews[s], l, avls[a], 0, 1'b0, PAT_RAND, PAT_RAND);
                    end
                end

                // ---- Part 2: viota.m / vid.v
                if (TEST_PART2) begin
                    foreach (pats[p])
                        run_vec(rvv_instr_pkg::VIOTA_M, sews[s], l, avls[a], 1'b1, pats[p], PAT_ZERO);
                    run_vec(rvv_instr_pkg::VID_V, sews[s], l, avls[a], 1'b1, PAT_ZERO, PAT_ZERO);
                    if (TEST_MASKED) foreach (v0_pats[k]) begin
                        run_vec(rvv_instr_pkg::VIOTA_M, sews[s], l, avls[a], 1'b0, PAT_ONES, v0_pats[k]);
                        run_vec(rvv_instr_pkg::VIOTA_M, sews[s], l, avls[a], 1'b0, PAT_RAND, v0_pats[k]);
                        run_vec(rvv_instr_pkg::VID_V,   sews[s], l, avls[a], 1'b0, PAT_ZERO, v0_pats[k]);
                    end
                end
            end

            // ---- Part 3: reserved encodings
            if (TEST_REJECT) begin
                if (regs > 1) begin
                    // vd not aligned to the register group
                    run_reject(rvv_instr_pkg::VIOTA_M, sews[s], l, VD_REG + 1, VS2_REG, 1'b1, "vd misaligned");
                    run_reject(rvv_instr_pkg::VID_V,   sews[s], l, VD_REG + 1, 0,       1'b1, "vd misaligned");
                end
                // viota: vs2 inside the vd group (lowest and highest register of the group)
                run_reject(rvv_instr_pkg::VIOTA_M, sews[s], l, VD_REG, VD_REG, 1'b1, "vs2 overlaps vd");
                if (regs > 1)
                    run_reject(rvv_instr_pkg::VIOTA_M, sews[s], l, VD_REG, VD_REG + regs - 1, 1'b1,
                               "vs2 overlaps vd");
                // masked: vd group contains v0
                run_reject(rvv_instr_pkg::VIOTA_M, sews[s], l, 0, VS2_REG + 8, 1'b0, "vd overlaps v0");
                run_reject(rvv_instr_pkg::VID_V,   sews[s], l, 0, 0,           1'b0, "vd overlaps v0");
                // vid.v with a nonzero vs2 field (reserved, RVV 15.9): one case per bit of the field
                for (int b = 0; b < 5; b++) begin
                    run_reject(rvv_instr_pkg::VID_V, sews[s], l, VD_REG, 1 << b, 1'b1, "vid vs2 != 0");
                    run_reject(rvv_instr_pkg::VID_V, sews[s], l, VD_REG, 1 << b, 1'b0, "vid vs2 != 0");
                end
            end
        end

        // summary
        repeat (5) @(posedge clk_i);
        $display("--------------------------------------------------------------");
        $display("tb_vpu_top_vmask_count: %0d cases, %0d failed, %0d errors",
                 case_count, case_failed, error_count);
        if (error_count == 0) $display("PASS");
        else                  $fatal(1, "FAIL");
        $finish;
    end

endmodule
