// Copyright 2026 CEIMM-UPM
// Solderpad Hardware License, Version 2.1, see LICENSE.md for details.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Ane Corral (ane.corral@upm.es)

    localparam logic [4:0] X_RD_VL   = 5'd1;
    localparam logic [4:0] X_AVL     = 5'd10;   
    localparam logic [4:0] X_ADDR    = 5'd11;   
    localparam logic [4:0] X_SCALAR  = 5'd12;   

    localparam int unsigned AVL_MAX  = 16'hFFFF; 

    // Signals
    logic clk_i;
    logic rst_ni;

    logic          x_issue_valid;
    logic          x_issue_ready;
    x_issue_req_t  x_issue_req;
    x_issue_resp_t x_issue_resp;
    logic          x_register_valid;
    logic          x_register_ready;
    x_register_t   x_register;
    logic          x_commit_valid;
    x_commit_t     x_commit;
    logic          x_result_valid;
    logic          x_result_ready;
    x_result_t     x_result;

    obi_req_t  [NUM_PORTS-1:0] obi_req;
    obi_resp_t [NUM_PORTS-1:0] obi_resp;

    initial begin
        clk_i = 1'b0;
        forever #5 clk_i = ~clk_i;
    end

    //----------------------------------------------------------------------
    // DUT + models
    //----------------------------------------------------------------------
    vpu_top #(
        .NrRgprPorts    (X_NUM_RS),
        .XLEN           (X_RFR_WIDTH),
        .readregflags_t (readregflags_t),
        .writeregflags_t(writeregflags_t),
        .id_t           (id_t),
        .hartid_t       (hartid_t),
        .x_issue_req_t  (x_issue_req_t),
        .x_issue_resp_t (x_issue_resp_t),
        .x_register_t   (x_register_t),
        .x_commit_t     (x_commit_t),
        .x_result_t     (x_result_t),
        .obi_req_t      (obi_req_t),
        .obi_resp_t     (obi_resp_t)
    ) dut (
        .clk_i,
        .rst_ni,
        .x_issue_valid_i   (x_issue_valid),
        .x_issue_ready_o   (x_issue_ready),
        .x_issue_req_i     (x_issue_req),
        .x_issue_resp_o    (x_issue_resp),
        .x_register_i      (x_register),
        .x_register_valid_i(x_register_valid),
        .x_register_ready_o(x_register_ready),
        .x_commit_valid_i  (x_commit_valid),
        .x_commit_i        (x_commit),
        .x_result_valid_o  (x_result_valid),
        .x_result_ready_i  (x_result_ready),
        .x_result_o        (x_result),
        .masters_resp_i    (obi_resp),
        .masters_req_o     (obi_req)
    );

    cvxif_cpu_model xif_model (
        .clk_i              (clk_i),
        .rst_ni             (rst_ni),
        .x_issue_valid_o    (x_issue_valid),
        .x_issue_ready_i    (x_issue_ready),
        .x_issue_req_o      (x_issue_req),
        .x_issue_resp_i     (x_issue_resp),
        .x_register_o       (x_register),
        .x_register_valid_o (x_register_valid),
        .x_register_ready_i (x_register_ready),
        .x_commit_valid_o   (x_commit_valid),
        .x_commit_o         (x_commit),
        .x_result_i         (x_result),
        .x_result_valid_i   (x_result_valid),
        .x_result_ready_o   (x_result_ready)
    );

    obi_mem_model #(
        .PORTS        (NUM_PORTS),
        .DATA_W       (OBI_DATA_W),
        .GNT_STALL_PCT(GNT_STALL_PCT),
        .RSP_LATENCY  (RSP_LATENCY),
        .RSP_EXTRA_MAX(RSP_EXTRA_MAX)
    ) mem (
        .clk_i (clk_i),
        .rst_ni(rst_ni),
        .req_i (obi_req),
        .resp_o(obi_resp)
    );

    //----------------------------------------------------------------------
    // Reset
    //----------------------------------------------------------------------
    id_t next_id;

    task automatic do_reset();
        rst_ni  = 1'b0;
        next_id = '0;
        repeat (3) @(posedge clk_i);
        rst_ni  = 1'b1;
        repeat (2) @(posedge clk_i);
    endtask

    // The vector register file has no reset: zero all NRVREG registers with
    // vmv.v.i at SEW=8, LMUL=8, vl=VLMAX (one instruction per 8-register group:
    // v0, v8, v16, v24), so no test reads X from a register it did not preload.
    // Call right after do_reset(). Leaves vtype at e8/m8; tests reconfigure anyway.
    task automatic init_vregs(input logic [4:0] simm5 = 5'd0);
        int  vlmax = vtb_vlmax(VLEN, 8, 3);
        bit  accepted;
        configure_vtype(8, 3, AVL_MAX, vlmax);
        for (int r = 0; r < 32; r += 8)
            issue_instr(vtb_enc_opi(rvv_instr_pkg::VMV_VI, 5'(r), 5'd0, simm5), '0, 1'b1,
                        $sformatf("init_vregs: vmv.v.i v%0d", r), accepted);
    endtask

    // Initialise only v0 (the mask register), so a datapath that reads v0 even for
    // unmasked instructions does not pick up X. One vmv.v.i at SEW=8, LMUL=1,
    // vl=VLMAX covers the whole register. Leaves vtype at e8/m1.
    task automatic init_v0(input logic [4:0] simm5 = 5'd0);
        int  vlmax = vtb_vlmax(VLEN, 8, 0);
        bit  accepted;
        configure_vtype(8, 0, AVL_MAX, vlmax);
        issue_instr(vtb_enc_opi(rvv_instr_pkg::VMV_VI, 5'd0, 5'd0, simm5), '0, 1'b1,
                    "init_v0: vmv.v.i v0", accepted);
    endtask

    // Global watchdog
    bit tb_timed_out   = 1'b0;                // set by the watchdog; forces TB_RESULT: FAIL
    bit tb_result_done = 1'b0;                // TB_RESULT line already printed
    initial begin
        #50ms;
        tb_timed_out = 1'b1;
        $fatal(1, "Global timeout");
    end

    //----------------------------------------------------------------------
    // Bookkeeping
    //----------------------------------------------------------------------
    int unsigned error_count  = 0;
    int unsigned case_count   = 0;
    int unsigned case_failed  = 0;
    int unsigned case_errors  = 0;            // errors of the case being run

    task automatic fail(input string msg);
        error_count++;
        case_errors++;
        if (case_errors <= 6) begin           // do not flood the log
            $error("[%0t] %s", $time, msg);
            // $stop;
        end
    endtask

    task automatic check(input bit cond, input string msg);
        if (!cond) fail(msg);
    endtask

    // Result line parsed by `make tb` / scripts/regress.py:
    //   TB_RESULT: PASS|FAIL <tb> cases=<n> failed=<m>
    // New tbs end their main initial block with tb_finish(). Tbs that still end with
    // their own PASS / $fatal / $finish get the same line from the final block below.
    // The Makefile also counts any "** Fatal" / "** Error" as FAIL, so an abort from
    // elsewhere (e.g. an encoder $fatal) is never reported as PASS.
    string tb_name = $sformatf("%m");

    function automatic void tb_print_result(input string note = "");
        $display("TB_RESULT: %s %s cases=%0d failed=%0d%s",
                 (error_count == 0 && !tb_timed_out) ? "PASS" : "FAIL",
                 tb_name, case_count, case_failed, note);
        tb_result_done = 1'b1;
    endfunction

    task automatic tb_finish();
        tb_print_result();
        if (error_count != 0) $fatal(1, "FAIL");
        $finish;
    endtask

    final begin
        if (!tb_result_done) tb_print_result(tb_timed_out ? " (timeout)" : "");
    end

    //----------------------------------------------------------------------
    // Instruction helpers
    //----------------------------------------------------------------------
    function automatic id_t alloc_id();
        id_t id = next_id;
        next_id++;
        return id;
    endfunction

    // vsetvli / vsetivli (immediate form when avl <= 31) and check of the returned vl
    // vta / vma default to the tb's VTA / VMA; pass them to test a different policy per case
    task automatic configure_vtype(input int sew, input int lmul_log2, input int avl,
                                   input int exp_vl, input bit vta = VTA, input bit vma = VMA);
        logic [10:0] vtype = vtb_vtype(sew, lmul_log2, vta, vma);
        id_t         id    = alloc_id();
        x_result_t   res;
        logic [31:0] instr;
        bit          accepted;

        if (avl <= 31) instr = vtb_vsetivli(X_RD_VL, 5'(avl), vtype);
        else           instr = vtb_vsetvli (X_RD_VL, X_AVL,   vtype);

        xif_model.queue_instruction(instr, HARTID, id, avl, 0);
        xif_model.wait_issue_resp(id, accepted);
        if (!accepted) fail($sformatf("vsetvli with ID=%h REJECTED", id));
        xif_model.wait_for_result(id, res);

        check(32'(res.data) == 32'(exp_vl),
              $sformatf("vl mismatch: got %0d, expected %0d", 32'(res.data), exp_vl));
    endtask

    // Issue any instruction. rs2 (optional, last) is the second scalar operand, e.g. the
    // byte stride of vlse/vsse; the CPU model forwards it for LOAD/STORE opcodes only.
    task automatic issue_instr_res(input logic [31:0] instr, input logic [31:0] rs1,
                                   input bit expect_accept, input string tag,
                                   output bit accepted, output x_result_t res,
                                   input logic [31:0] rs2 = '0);
        id_t id = alloc_id();

        res = '0;
        xif_model.queue_instruction(instr, HARTID, id, rs1, rs2);
        xif_model.wait_issue_resp(id, accepted);

        if (accepted !== expect_accept)
            fail($sformatf("%s: instruction with ID=%h  %s but %s was expected", tag, id,
                           accepted ? "ACCEPTED" : "REJECTED",
                           expect_accept ? "accept" : "reject"));
        if (accepted) xif_model.wait_for_result(id, res);
    endtask

    task automatic issue_instr(input logic [31:0] instr, input logic [31:0] rs1,
                               input bit expect_accept, input string tag,
                               output bit accepted, input logic [31:0] rs2 = '0);
        x_result_t res;
        issue_instr_res(instr, rs1, expect_accept, tag, accepted, res, rs2);
    endtask

    //----------------------------------------------------------------------
    // Memory helpers
    //----------------------------------------------------------------------
    function automatic logic [31:0] read_elem(input bit [31:0] base, input int idx,
                                              input int sew);
        logic [31:0] v = '0;
        for (int b = 0; b < sew / 8; b++)
            v[8*b +: 8] = mem.read8(base + idx * (sew / 8) + b);
        return v;
    endfunction
