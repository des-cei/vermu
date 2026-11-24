// Copyright 2026 CEIMM-UPM
// Solderpad Hardware License, Version 2.1, see LICENSE.md for details.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Ane Corral (ane.corral@upm.es)

`timescale 1ns/1ps

`define VPU_VRF_BYTE

// -----------------------------------------------------------------------------
// Strided loads / stores: vlse8/16/32.v and vsse8/16/32.v
//
//   vlse<eew>.v vd,  (rs1), rs2   vd[i]          = mem[rs1 + i*rs2]   (EEW bits)
//   vsse<eew>.v vs3, (rs1), rs2   mem[rs1+i*rs2] = vs3[i]
//
// EMUL = (EEW/SEW) * LMUL as for unit-stride, vd/vs3 aligned to the EMUL group.
// Part 1 (vlse): the register group is peeked (VRF) and also stored back with a
//                unit-stride vse.
// Part 2 (vsse): the group is preloaded with a unit-stride vle, then stored with a
//                stride; the gap bytes between elements must keep their sentinel.
// -----------------------------------------------------------------------------
module tb_vpu_top_lsu_strided;

    import cvxif_types_pkg::*;
    import obi_pkg::*;
    import vpu_pkg::*;
    import tb_vpu_pkg::*;

    //----------------------------------------------------------------------
    // Configuration 
    //----------------------------------------------------------------------
    localparam int unsigned VLEN          = VPU_VLEN;
    localparam int unsigned ELEN          = 32;
    localparam int unsigned NUM_PORTS     = VPU_N_IPU;     
    localparam int unsigned OBI_DATA_W    = 32;
    localparam bit          VTA           = 1'b1;
    localparam bit          VMA           = 1'b1;
    localparam hartid_t     HARTID        = 1;

    localparam bit          VERBOSE_PASS  = 1'b0;  
    localparam int          LMUL_LOG2_MIN = -2;    // vpu_pkg::lmul_e has no 1/8

    // Test selection
    localparam bit          TEST_VLSE     = 1'b1;
    localparam bit          TEST_VSSE     = 1'b1;
    localparam bit          TEST_VL0      = 1'b1;  // vl = 0: no bus access, vd untouched
    localparam bit          CHECK_TAIL    = 1'b1;  // vlse tail: undisturbed or all ones (vta=1)
    // Stride 0 and negative strides are legal RVV but obione cannot express them
    // (unsigned, non-zero stride). Enable once the LSU handles them: a hang ends
    // the run through the CV-X-IF model timeout.
    localparam bit          TEST_SPECIAL_STRIDES = 1'b0;

    // Stress knobs for the memory model
    localparam int unsigned GNT_STALL_PCT = 0;
    localparam int unsigned RSP_LATENCY   = 1;
    localparam int unsigned RSP_EXTRA_MAX = 0;

    // Memory map used by the tests (far apart: a span is up to 8*VLENB*max_stride_mult)
    localparam logic [31:0] SRC_BASE  = 32'h0001_0000;
    localparam logic [31:0] DST_BASE  = 32'h0004_0000;
    localparam int unsigned GUARD     = 16;
    localparam logic [7:0]  SENTINEL  = 8'hAA;

    // Scalar register holding the stride (the model passes the value directly)
    localparam logic [4:0]  X_STRIDE  = 5'd13;

    `include "tb_vpu_common.svh"

    `ifdef VPU_VRF_BYTE
        localparam int VRF_FRAG_W = VPU_N_IPU * ELEN;
        function automatic logic [7:0] vrf_byte(input int vreg_i, input int byte_i);
            logic [VRF_FRAG_W-1:0] frag;
            frag = dut.i_vregfile.vreg[vreg_i][(byte_i * 8) / VRF_FRAG_W];
            return frag[((byte_i * 8) % VRF_FRAG_W) +: 8];
        endfunction
    `endif

    localparam int VLENB = VLEN / 8;

    //----------------------------------------------------------------------
    // Helpers
    //----------------------------------------------------------------------
    function automatic string lmul_str(input int lmul_log2);
        return (lmul_log2 >= 0) ? $sformatf("%0d", 1 << lmul_log2)
                                : $sformatf("1/%0d", 1 << -lmul_log2);
    endfunction

    function automatic string emul_str(input int sew, input int lmul_log2, input int eew);
        int x8 = vtb_emul_x8(sew, lmul_log2, eew);
        if (!vtb_emul_legal(sew, lmul_log2, eew)) return "illegal";
        return (x8 >= 8) ? $sformatf("%0d", x8 / 8) : $sformatf("1/%0d", 8 / x8);
    endfunction

    // Address of element i (stride is a signed XLEN value)
    function automatic logic [31:0] elem_addr(input logic [31:0] base, input int i,
                                              input int stride);
        return base + 32'(i * stride);
    endfunction

    // Bytes spanned by vl elements: lowest .. highest touched address
    function automatic void span_of(input logic [31:0] base, input int vl, input int stride,
                                    input int ebytes, output logic [31:0] lo,
                                    output logic [31:0] hi);
        logic [31:0] first = base;
        logic [31:0] last  = elem_addr(base, (vl > 0) ? vl - 1 : 0, stride);
        lo = (stride < 0) ? last  : first;
        hi = ((stride < 0) ? first : last) + ebytes;
    endfunction

    // Register-group bytes of vd: whole registers (fractional EMUL still owns one)
    function automatic int group_bytes(input int emul_x8);
        return vtb_emul_regs(emul_x8) * VLENB;
    endfunction

    typedef logic [7:0] vrf_snap_t [];

    function automatic vrf_snap_t vrf_snapshot(input int vd, input int nbytes);
        vrf_snap_t s = new[nbytes];
        `ifdef VPU_VRF_BYTE
            for (int b = 0; b < nbytes; b++) s[b] = vrf_byte(vd + b / VLENB, b % VLENB);
        `endif
        return s;
    endfunction

    // Fill [base, base+n) with i+start, but never with SENTINEL (keeps gaps distinguishable)
    function automatic void fill_pattern(input logic [31:0] base, input int n,
                                         input logic [7:0] start);
        for (int i = 0; i < n; i++) begin
            logic [7:0] v = 8'(start + i);
            mem.write8(base + i, (v == SENTINEL) ? 8'h55 : v);
        end
    endfunction

    //----------------------------------------------------------------------
    // Part 1: vlse<eew>.v
    //----------------------------------------------------------------------
    task automatic run_vlse(input vtb_lsu_case_t c, input int stride);
        int  ebytes   = c.eew / 8;
        int  emul_x8  = vtb_emul_x8(c.sew, c.lmul_log2, c.eew);
        bit  emul_ok  = vtb_emul_legal(c.sew, c.lmul_log2, c.eew);
        bit  align_ok = emul_ok && vtb_vreg_aligned(c.vd, emul_x8);
        bit  legal    = emul_ok && align_ok;
        int  vlmax    = vtb_vlmax(VLEN, c.sew, c.lmul_log2);
        int  exp_vl   = vtb_expected_vl(c.avl, vlmax);
        int  nbytes   = exp_vl * ebytes;                 // packed bytes in the register group
        int  gbytes   = emul_ok ? group_bytes(emul_x8) : VLENB;
        logic [31:0] lo, hi;
        vrf_snap_t   vrf_old;
        bit          accepted;
        string       tag;

        tag = $sformatf("vlse%0d.v v%0d, stride=%0d  SEW=%0d LMUL=%s EMUL=%s avl=%0d vl=%0d",
                        c.eew, c.vd, stride, c.sew, lmul_str(c.lmul_log2),
                        emul_str(c.sew, c.lmul_log2, c.eew), c.avl, exp_vl);

        case_errors = 0;
        case_count++;

        // memory: every byte of the strided window initialised (gaps included)
        span_of(SRC_BASE, exp_vl, stride, ebytes, lo, hi);
        mem.clear_mem();
        if (exp_vl > 0) fill_pattern(lo, hi - lo, 8'h01);
        mem.fill(DST_BASE, gbytes + GUARD, SENTINEL);

        configure_vtype(c.sew, c.lmul_log2, c.avl, exp_vl);

        vrf_old = vrf_snapshot(c.vd, (c.vd + gbytes / VLENB <= 32) ? gbytes : VLENB);

        mem.clear_log();
        issue_instr(vtb_vlse(c.eew, 5'(c.vd), X_ADDR, X_STRIDE), SRC_BASE, legal,
                    {"vlse: ", tag}, accepted, 32'(stride));

        if (legal && accepted) begin
            check(mem.count_writes() == 0, {"vlse performed bus writes: ", tag});
            if (exp_vl > 0) begin
                check(mem.reads_within(lo, hi), {"vlse read outside the strided window: ", tag});
                check(mem.uninit_reads == 0, {"vlse read bytes beyond the strided window: ", tag});
            end else begin
                check(mem.access_log.size() == 0, {"vlse with vl=0 touched the bus: ", tag});
            end

            `ifdef VPU_VRF_BYTE
                // body: element i <- mem[SRC + i*stride]
                for (int i = 0; i < exp_vl; i++)
                    for (int k = 0; k < ebytes; k++) begin
                        int         b   = i * ebytes + k;
                        logic [7:0] got = vrf_byte(c.vd + b / VLENB, b % VLENB);
                        logic [7:0] exp = mem.read8(elem_addr(SRC_BASE, i, stride) + k);
                        if (got !== exp)
                            fail($sformatf("%s: VRF elem %0d byte %0d (v%0d): got %02h exp %02h",
                                           tag, i, k, c.vd + b / VLENB, got, exp));
                    end
                // tail (and the whole group when vl = 0): undisturbed, or all ones if vta=1
                if (CHECK_TAIL || exp_vl == 0)
                    for (int b = nbytes; b < gbytes; b++) begin
                        logic [7:0] got = vrf_byte(c.vd + b / VLENB, b % VLENB);
                        bit ok = (got === vrf_old[b]) || (VTA && exp_vl > 0 && got === 8'hFF);
                        if (!ok)
                            fail($sformatf("%s: VRF %s byte %0d (v%0d): got %02h, was %02h",
                                           tag, (exp_vl == 0) ? "vl=0" : "tail", b,
                                           c.vd + b / VLENB, got, vrf_old[b]));
                    end
            `endif

            if (VERBOSE_PASS)
                $display("    vlse : %0d elements in %0d bus reads", exp_vl, mem.count_reads());

            // black-box: store the group contiguously and compare with the gathered data
            if (exp_vl > 0) begin
                mem.clear_log();
                issue_instr(vtb_vse(c.eew, 5'(c.vd), X_ADDR), DST_BASE, 1'b1,
                            {"vse after vlse: ", tag}, accepted);
                if (accepted)
                    for (int b = 0; b < nbytes + GUARD; b++) begin
                        logic [7:0] exp = (b < nbytes)
                            ? mem.read8(elem_addr(SRC_BASE, b / ebytes, stride) + b % ebytes)
                            : SENTINEL;
                        logic [7:0] got = mem.read8(DST_BASE + b);
                        if (got !== exp)
                            fail($sformatf("%s: vse dump [%0d] = %02h, expected %02h (%s)",
                                           tag, b, got, exp, (b < nbytes) ? "data" : "guard"));
                    end
            end
        end else if (!legal && !accepted) begin
            check(mem.access_log.size() == 0, {"rejected vlse still touched the bus: ", tag});
        end

        finish_case(tag, legal, emul_ok);
    endtask

    //----------------------------------------------------------------------
    // Part 2: vsse<eew>.v
    //----------------------------------------------------------------------
    task automatic run_vsse(input vtb_lsu_case_t c, input int stride);
        int  ebytes   = c.eew / 8;
        int  emul_x8  = vtb_emul_x8(c.sew, c.lmul_log2, c.eew);
        bit  emul_ok  = vtb_emul_legal(c.sew, c.lmul_log2, c.eew);
        bit  align_ok = emul_ok && vtb_vreg_aligned(c.vd, emul_x8);
        bit  legal    = emul_ok && align_ok;
        int  vlmax    = vtb_vlmax(VLEN, c.sew, c.lmul_log2);
        int  exp_vl   = vtb_expected_vl(c.avl, vlmax);
        int  nbytes   = exp_vl * ebytes;
        int  win      = (exp_vl > 0) ? 0 : VLENB;        // checked window when nothing is stored
        logic [31:0] lo, hi;
        bit          accepted;
        string       tag;

        tag = $sformatf("vsse%0d.v v%0d, stride=%0d  SEW=%0d LMUL=%s EMUL=%s avl=%0d vl=%0d",
                        c.eew, c.vd, stride, c.sew, lmul_str(c.lmul_log2),
                        emul_str(c.sew, c.lmul_log2, c.eew), c.avl, exp_vl);

        case_errors = 0;
        case_count++;

        span_of(DST_BASE, exp_vl, stride, ebytes, lo, hi);
        if (exp_vl == 0) begin lo = DST_BASE; hi = DST_BASE + win; end

        mem.clear_mem();
        fill_pattern(SRC_BASE, (nbytes > 0) ? nbytes : VLENB, 8'h01);  // SRC[b] = b+1
        mem.fill(lo - GUARD, (hi - lo) + 2 * GUARD, SENTINEL);

        configure_vtype(c.sew, c.lmul_log2, c.avl, exp_vl);

        // preload the source group (unit stride, same EEW -> same EMUL and legality)
        if (legal && exp_vl > 0) begin
            issue_instr(vtb_vle(c.eew, 5'(c.vd), X_ADDR), SRC_BASE, 1'b1,
                        {"vle preload: ", tag}, accepted);
        end

        mem.clear_log();
        issue_instr(vtb_vsse(c.eew, 5'(c.vd), X_ADDR, X_STRIDE), DST_BASE, legal,
                    {"vsse: ", tag}, accepted, 32'(stride));

        if (legal && accepted) begin
            check(mem.count_reads() == 0, {"vsse performed bus reads: ", tag});
            if (exp_vl > 0)
                check(mem.writes_within(lo, hi),
                      {"vsse wrote outside the strided window: ", tag});
            else
                check(mem.access_log.size() == 0, {"vsse with vl=0 touched the bus: ", tag});
            if (VERBOSE_PASS)
                $display("    vsse : %0d elements in %0d bus writes", exp_vl, mem.count_writes());
        end else if (!legal && !accepted) begin
            check(mem.access_log.size() == 0, {"rejected vsse still touched the bus: ", tag});
        end

        // Expected image of [lo-GUARD, hi+GUARD): elements where written, sentinel elsewhere
        // (gap bytes between elements included). Holds for rejected / vl=0 cases too.
        if (!legal || accepted) begin
            int n = (hi - lo) + 2 * GUARD;
            logic [7:0] exp_img [] = new[n];
            foreach (exp_img[j]) exp_img[j] = SENTINEL;
            if (legal)
                for (int i = 0; i < exp_vl; i++)
                    for (int k = 0; k < ebytes; k++)
                        exp_img[elem_addr(DST_BASE, i, stride) + k - (lo - GUARD)] =
                            mem.read8(SRC_BASE + i * ebytes + k);
            for (int j = 0; j < n; j++) begin
                logic [31:0] a   = lo - GUARD + j;
                logic [7:0]  got = mem.read8(a);
                if (got !== exp_img[j]) begin
                    int off = int'(a - DST_BASE);
                    fail($sformatf("%s: MEM[DST%s%0d] = %02h, expected %02h (%s)",
                                   tag, (off < 0) ? "" : "+", off, got, exp_img[j],
                                   (exp_img[j] === SENTINEL) ? "gap/guard" : "element"));
                end
            end
        end

        finish_case(tag, legal, emul_ok);
    endtask

    task automatic finish_case(input string tag, input bit legal, input bit emul_ok);
        if (case_errors != 0) case_failed++;
        if (case_errors != 0 || VERBOSE_PASS)
            $display("[%0t] %s  %s  [%s]", $time, (case_errors != 0) ? "FAIL" : "PASS", tag,
                     legal ? "legal" : (emul_ok ? "illegal: vd misaligned" : "illegal: EMUL"));
    endtask

    //----------------------------------------------------------------------
    // Test sequence
    //----------------------------------------------------------------------
    int sews [3] = '{8, 16, 32};
    int eews [3] = '{8, 16, 32};
    // stride = mult * EEW bytes: 1 (== unit stride), gaps of 1, 2 and 4 elements
    int stride_mults [4] = '{1, 2, 3, 5};
    int special_mults [3] = '{0, -1, -3};

    task automatic run_one(input bit is_store, input vtb_lsu_case_t c, input int stride);
        if (is_store) run_vsse(c, stride);
        else          run_vlse(c, stride);
    endtask

    task automatic sweep(input bit is_store);
        vtb_lsu_case_t c;
        int  vlmax, emul_x8, eb;
        int  avls [4];

        foreach (sews[s]) for (int l = LMUL_LOG2_MIN; l <= 3; l++) foreach (eews[e]) begin
            if (!vtb_vtype_legal(sews[s], l, ELEN)) continue;   // vsetvli itself would set vill

            vlmax   = vtb_vlmax(VLEN, sews[s], l);
            emul_x8 = vtb_emul_x8(sews[s], l, eews[e]);
            eb      = eews[e] / 8;
            avls    = '{1, 5, vlmax / 2 + 1, vlmax};   // one / odd / crossing regs / full

            foreach (stride_mults[m]) foreach (avls[a]) begin
                if (avls[a] < 1) continue;
                c = '{sew: sews[s], lmul_log2: l, eew: eews[e], vd: 8, avl: avls[a]};
                run_one(is_store, c, stride_mults[m] * eb);
            end

            if (TEST_SPECIAL_STRIDES)
                foreach (special_mults[m]) begin
                    c = '{sew: sews[s], lmul_log2: l, eew: eews[e], vd: 8, avl: vlmax};
                    run_one(is_store, c, special_mults[m] * eb);
                end

            // vl = 0: nothing accessed, nothing written
            if (TEST_VL0) begin
                c = '{sew: sews[s], lmul_log2: l, eew: eews[e], vd: 8, avl: 0};
                run_one(is_store, c, 2 * eb);
            end

            // vd/vs3 not aligned to the EMUL register group -> must be rejected
            if (vtb_emul_legal(sews[s], l, eews[e]) && vtb_emul_regs(emul_x8) > 1) begin
                c = '{sew: sews[s], lmul_log2: l, eew: eews[e], vd: 9, avl: vlmax};
                run_one(is_store, c, 2 * eb);
            end
        end
    endtask

    initial begin
        vtb_lsu_case_t c;

        do_reset();
        init_vregs();

        // Directed sanity checks: SEW=32, LMUL=1, EEW=32, 3 elements, stride of 2 elements
        c = '{sew: 32, lmul_log2: 0, eew: 32, vd: 8, avl: 3};
        if (TEST_VLSE) run_vlse(c, 8);
        if (TEST_VSSE) run_vsse(c, 8);

        if (TEST_VLSE) sweep(1'b0);
        if (TEST_VSSE) sweep(1'b1);

        // Summary
        repeat (5) @(posedge clk_i);
        $display("--------------------------------------------------------------");
        $display("tb_vpu_top_lsu_strided: %0d cases, %0d failed, %0d errors",
                 case_count, case_failed, error_count);
        if (error_count == 0) $display("PASS");
        else                  $fatal(1, "FAIL");
        $finish;
    end

endmodule
