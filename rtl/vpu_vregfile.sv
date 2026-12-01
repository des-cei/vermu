// Copyright 2026 CEIMM-UPM
// Solderpad Hardware License, Version 2.1, see LICENSE.md for details.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Ane Corral (ane.corral@upm.es)

module vpu_vregfile
    import vpu_pkg::*;
    import rvv_instr_pkg::*;
(
    input logic clk_i,
    input logic rst_ni,

    input  dw_t wdata_i [2:0],
    output dw_t rdata1_o [2:0],
    output dw_t rdata2_o [2:0],
    output dw_t rdata_vd_o [2:0],

    if_xif_exe.register_file if_monitor_valu,
    if_xif_exe.register_file if_monitor_vlsu,
    if_xif_exe.register_file if_monitor_vsld
);

    localparam int unsigned NUM_FRAGS = VPU_VLEN / (VPU_N_IPU * ELEN);   // = number of banks
    localparam int unsigned NUM_FU    = 3;
    localparam int unsigned N_RP      = 3;                               // read ports per bank
    localparam int unsigned RP_VS1    = 0;
    localparam int unsigned RP_VS2    = 1;
    localparam int unsigned RP_VD     = 2;                              
    localparam int unsigned VREG_W    = $clog2(NRVREG);

    ////////////////////////
    // Monitored FU state //
    ////////////////////////

    vpu_decoded_t decoded_req [3];

    assign decoded_req[FU_VALU] = if_monitor_valu.exe_wrapper_result.instr_decoded;
    assign decoded_req[FU_VLSU] = if_monitor_vlsu.exe_wrapper_result.instr_decoded;
    assign decoded_req[FU_VSLD] = if_monitor_vsld.exe_wrapper_result.instr_decoded;

    logic [4:0] raddr1 [3];

    assign raddr1[FU_VALU] = if_monitor_valu.exe_wrapper_result.instr_fragment.dispatch_vs1;
    assign raddr1[FU_VLSU] = if_monitor_vlsu.exe_wrapper_result.instr_fragment.dispatch_vs1;
    assign raddr1[FU_VSLD] = if_monitor_vsld.exe_wrapper_result.instr_fragment.dispatch_vs1;

    logic [4:0] raddr2 [3];

    assign raddr2[FU_VALU] = if_monitor_valu.exe_wrapper_result.instr_fragment.dispatch_vs2;
    assign raddr2[FU_VLSU] = if_monitor_vlsu.exe_wrapper_result.instr_fragment.dispatch_vs2;
    assign raddr2[FU_VSLD] = if_monitor_vsld.exe_wrapper_result.instr_fragment.dispatch_vs2;

    logic [4:0] vd [3];

    assign vd[FU_VALU] = if_monitor_valu.exe_wrapper_result.instr_fragment.dispatch_vd;
    assign vd[FU_VLSU] = if_monitor_vlsu.exe_wrapper_result.instr_fragment.dispatch_vd;
    assign vd[FU_VSLD] = if_monitor_vsld.exe_wrapper_result.instr_fragment.dispatch_vd;

    dispatch_sideband_t issue_frag [3];
    dispatch_sideband_t res_frag [3];

    assign issue_frag[FU_VALU] = if_monitor_valu.wrapper_exe_instr_issue.instr_fragment;
    assign issue_frag[FU_VLSU] = if_monitor_vlsu.wrapper_exe_instr_issue.instr_fragment;
    assign issue_frag[FU_VSLD] = if_monitor_vsld.wrapper_exe_instr_issue.instr_fragment;

    assign res_frag[FU_VALU] = if_monitor_valu.exe_wrapper_result.instr_fragment;
    assign res_frag[FU_VLSU] = if_monitor_vlsu.exe_wrapper_result.instr_fragment;
    assign res_frag[FU_VSLD] = if_monitor_vsld.exe_wrapper_result.instr_fragment;

    // Read request valid
    logic [2:0] rf_re;

    assign rf_re[FU_VALU] = if_monitor_valu.wrapper_exe_instr_valid;
    assign rf_re[FU_VLSU] = if_monitor_vlsu.wrapper_exe_instr_valid;
    assign rf_re[FU_VSLD] = if_monitor_vsld.wrapper_exe_instr_valid;

    // Write request valid
    logic [2:0] rf_we;

    assign rf_we[FU_VALU] = if_monitor_valu.exe_wrapper_result.xif_fifo_result.result_valid_exec_o;
    assign rf_we[FU_VLSU] = if_monitor_vlsu.exe_wrapper_result.xif_fifo_result.result_valid_exec_o;
    assign rf_we[FU_VSLD] = (decoded_req[FU_VSLD].instr_enum == VMV_XS ||
                            ((decoded_req[FU_VSLD].instr_enum == VMV_SX) && (decoded_req[FU_VSLD].vl == '0)) ||
                            ((decoded_req[FU_VSLD].is_reduction) && (decoded_req[FU_VSLD].vl == '0))) ? '0: if_monitor_vsld.exe_wrapper_result.xif_fifo_result.result_valid_exec_o;

    //////////////
    // Requests //
    //////////////

    typedef logic [ROW_W-1:0] bank_idx_t;

    typedef struct packed {
        logic              valid;
        logic [VREG_W-1:0] vreg;
        bank_idx_t         bank;
    } vrf_rreq_t;

    typedef struct packed {
        logic              valid;
        logic [VREG_W-1:0] vreg;
        bank_idx_t         bank;
        dw_t               wdata;
        dw_t               wbe;        // bit enable
    } vrf_wreq_t;

    typedef struct packed {
        dw_t wdata;
        dw_t wbe;
    } vrf_wpayload_t;

    vrf_rreq_t rreq [NUM_FU][N_RP];
    logic      rgnt [NUM_FU][N_RP];
    vrf_wreq_t wreq [NUM_FU];

    // Request for row `bank` hits bank b (a single bank is always hit)
    function automatic logic hits_bank(input bank_idx_t bank, input int unsigned b);
        return (NUM_FRAGS == 1) || (bank == bank_idx_t'(b));
    endfunction

    function automatic int unsigned bank_of(input bank_idx_t bank);
        return (NUM_FRAGS == 1) ? 0 : int'(bank);
    endfunction

    ///////////////////////////////
    // Read/write data functions //
    ///////////////////////////////

    // Slice sel of a row split in 2^sh parts, moved to bit 0
    function automatic dw_t row_slice(input dw_t row, input logic [1:0] sh, input logic [SEL_W-1:0] sel);
        return row >> ({sel, {LOG2_DW{1'b0}}} >> sh);
    endfunction

    function automatic dw_t active_elements_mask(
        input vpu_decoded_t          req,
        input sew_e                  eew_op,
        input vl_t                   elem_base,
        input vl_t                   fragment_vl
    );

        dw_t        mask;
        logic [1:0] lg_bpe;
        vl_t        element_index, global_element;

        mask   = '0;
        lg_bpe = get_eew_log2_bytes(eew_op);

        for (int byte_index = 0; byte_index < $bits(dw_t)/8; byte_index++) begin
            element_index  = vl_t'(byte_index) >> lg_bpe;
            global_element = elem_base + element_index;

            if ((req.instr_enum == VMV_XS) &&
                (element_index < fragment_vl)) begin
                mask[8 * byte_index +: 8] = '1;
            end else if ((element_index < fragment_vl) &&
                (global_element >= req.vstart) &&
                (global_element < req.vl)) begin
                mask[8 * byte_index +: 8] = '1;
            end else if ((req.instr_enum == VMVNRR_V) && (global_element >= req.vstart)) begin  // TODO: move to result interface in unit
                mask[8 * byte_index +: 8] = '1;
            end
        end

        return mask;
    endfunction

    // log2(elements per row) of the vd write: one bit per element for bitcount ops
    function automatic logic [LOG2_EPF_W-1:0] wr_lg_epf(input vpu_decoded_t req);
        return is_bitcount(req.is_mask, req.instr_enum) ? LOG2_EPF_W'(LOG2_DW) : get_lg_epf(req.eew_vd);
    endfunction

    // Data + bit enable of one fragment write.
    // wbe = 0 keeps old contents (prestart, undisturbed tail/inactive, element of another step)
    function automatic vrf_wpayload_t write_payload(
        input vpu_decoded_t       req,
        input dw_t                result_data,
        input dw_t                v0_frag,
        input dispatch_sideband_t frag_int
    );

        logic in_step, active;
        logic                  bitcount = is_bitcount(req.is_mask, req.instr_enum);
        vrf_wpayload_t         pl       = '0;
        logic [1:0]            lg_bpe   = get_eew_log2_bytes(req.eew_vd);                     // bpe = 1 << lg_bpe
        logic [LOG2_EPF_W-1:0] lg_epf   = wr_lg_epf(req);                                     // epf = 1 << lg_epf
        vl_t                   row_g0   = (frag_int.elem_base >> lg_epf) << lg_epf;           // round down. global idx of element 0 in this row

        vl_t  vl_eff = req.is_reduction ? vl_t'(1) : req.vl;
        vl_t  g;

        // vstart >= vl: no element updated, tail included
        if ((req.vstart >= req.vl) && (req.instr_enum != VMVNRR_V) && (req.instr_enum != VMV_XS))
            return pl;
        // Bit operation writing
        if (bitcount) begin
            for (int i = 0; i < DW; i++) begin
                g       = row_g0 + vl_t'(i);
                in_step = (g >= frag_int.elem_base) && (g < frag_int.elem_base + frag_int.elements);
                if (g < req.vstart) begin ;                                         // prestart: undisturbed
                end else if (g >= vl_eff) begin
                    if (req.vtype.vta) begin                                        // tail
                        pl.wdata[i] = 1'b1;
                        pl.wbe[i]   = 1'b1;
                    end
                end else if (in_step) begin                                         // body of this step
                    active = req.vm || v0_frag[g[LOG2_DW-1:0]];
                    if (active) begin
                        pl.wdata[i] = result_data[i];
                        pl.wbe[i]   = 1'b1;
                    end else if (req.vtype.vma) begin
                        pl.wdata[i] = 1'b1;
                        pl.wbe[i]   = 1'b1;
                    end
                end
                // else: body element owned by another step (narrowing half-row)
            end
        end else begin
            // Element writing
            for (int b = 0; b < DW/8; b++) begin
                g       = row_g0 + (vl_t'(b) >> lg_bpe);
                in_step = (g >= frag_int.elem_base) && (g < frag_int.elem_base + frag_int.elements);
                if (g < req.vstart) begin
                    ;                                                               // prestart: undisturbed
                end else if ((g >= vl_eff) && (req.instr_enum != VMVNRR_V)) begin
                    if (req.vtype.vta) begin                                        // tail
                        pl.wdata[8*b +: 8] = 8'hFF;
                        pl.wbe  [8*b +: 8] = 8'hFF;
                    end
                end else if (in_step) begin                                         // body of this step
                    active = req.vm || req.is_reduction || v0_frag[g[LOG2_DW-1:0]];
                    if (active) begin
                        pl.wdata[8*b +: 8] = result_data[8*b +: 8];
                        pl.wbe  [8*b +: 8] = 8'hFF;
                    end else if (req.vtype.vma) begin
                        pl.wdata[8*b +: 8] = 8'hFF;
                        pl.wbe  [8*b +: 8] = 8'hFF;
                    end
                end
                // else: body element owned by another step (narrowing half-row)
            end
        end
        return pl;
    endfunction

    /////////////
    // v0 mask //
    /////////////

    // Copy of v0, updated with every write to v0 (same data and bit enable as the bank).
    // It serves the mask of every masked write.
    logic [NUM_FRAGS-1:0][DW-1:0] v0_q;

    // v0 fragment holding the mask bits of the row that starts at row_g0
    function automatic dw_t v0_frag_of(input logic [NUM_FRAGS-1:0][DW-1:0] v0, input vl_t row_g0);
        return (NUM_FRAGS == 1) ? v0[0] : v0[bank_idx_t'(row_g0 >> LOG2_DW)];
    endfunction

    //////////////////////
    // Request building //
    //////////////////////

    always_comb begin : build_read_requests
        for (int fu = 0; fu < NUM_FU; fu++) begin
            rreq[fu][RP_VS1] = '{valid: rf_re[fu] & decoded_req[fu].uses_vs1,    vreg: VREG_W'(raddr1[fu]), bank: issue_frag[fu].row_vs1};
            rreq[fu][RP_VS2] = '{valid: rf_re[fu] & decoded_req[fu].uses_vs2,    vreg: VREG_W'(raddr2[fu]), bank: issue_frag[fu].row_vs2};
            rreq[fu][RP_VD]  = '{valid: rf_re[fu] & decoded_req[fu].uses_vd_src, vreg: VREG_W'(vd[fu]),     bank: issue_frag[fu].row_vd};       // VSLD never uses
            // N_RP read ports per bank: every request is served in the cycle it is made
            for (int p = 0; p < N_RP; p++)
                rgnt[fu][p] = rreq[fu][p].valid;
        end
    end

    vrf_wpayload_t wpayload [NUM_FU];

    dw_t           v0_frag_wr [NUM_FU];   // v0 fragment used by each FU's write

    always_comb begin : build_write_requests
        vl_t row_g0;
        for (int fu = 0; fu < NUM_FU; fu++) begin
            row_g0 = (res_frag[fu].elem_base >> wr_lg_epf(decoded_req[fu])) << wr_lg_epf(decoded_req[fu]);
            v0_frag_wr[fu] = v0_frag_of(v0_q, row_g0);
            wpayload[fu] = write_payload(
                decoded_req[fu],
                wdata_i[fu] << (int'(res_frag[fu].sel_vd) * (DW >> decoded_req[fu].sh_vd)),
                v0_frag_wr[fu],
                res_frag[fu]
            );
            wreq[fu] = '{valid: rf_we[fu] && res_frag[fu].vd_we && !decoded_req[fu].is_store,
                         vreg:  VREG_W'(vd[fu]),
                         bank:  res_frag[fu].row_vd,
                         wdata: wpayload[fu].wdata,
                         wbe:   wpayload[fu].wbe};
        end
    end

    ////////////////////////////
    // Requests to bank ports //
    ////////////////////////////

    logic [NUM_FRAGS-1:0][N_RP-1:0][VREG_W-1:0] bank_raddr;
    logic [NUM_FRAGS-1:0][N_RP-1:0][DW-1:0]     bank_rdata;
    logic [NUM_FRAGS-1:0]                       bank_we;
    logic [NUM_FRAGS-1:0][VREG_W-1:0]           bank_waddr;
    logic [NUM_FRAGS-1:0][DW-1:0]               bank_wdata;
    logic [NUM_FRAGS-1:0][DW-1:0]               bank_wbe;

    // One-hot AND-OR mux: each bank port takes the request of the FU that hits it
    always_comb begin : bank_port_mux
        for (int b = 0; b < NUM_FRAGS; b++) begin
            for (int p = 0; p < N_RP; p++) begin
                bank_raddr[b][p] = '0;
                for (int fu = 0; fu < NUM_FU; fu++)
                    if (rreq[fu][p].valid && hits_bank(rreq[fu][p].bank, b))
                        bank_raddr[b][p] |= rreq[fu][p].vreg;
            end
            bank_we[b]    = 1'b0;
            bank_waddr[b] = '0;
            bank_wdata[b] = '0;
            bank_wbe[b]   = '0;
            for (int fu = 0; fu < NUM_FU; fu++) begin
                if (wreq[fu].valid && hits_bank(wreq[fu].bank, b)) begin
                    bank_we[b]    |= 1'b1;
                    bank_waddr[b] |= wreq[fu].vreg;
                    bank_wdata[b] |= wreq[fu].wdata;
                    bank_wbe[b]   |= wreq[fu].wbe;
                end
            end
        end
    end

    //////////////
    // VRegfile //
    //////////////

`ifdef FPGA_SYNTHESIS
    vregfile_fpga #(
`else
    vregfile #(
`endif
        .NumBanks  (NUM_FRAGS),
        .NumWords  (NRVREG),
        .DataWidth (DW),
        .NumRPorts (N_RP)
    ) i_vregfile_mem (
        .clk_i   (clk_i),
        .rst_ni  (rst_ni),
        .raddr_i (bank_raddr),
        .rdata_o (bank_rdata),
        .we_i    (bank_we),
        .waddr_i (bank_waddr),
        .wdata_i (bank_wdata),
        .wbe_i   (bank_wbe)
    );

    always_ff @(posedge clk_i) begin : v0_shadow
        for (int b = 0; b < NUM_FRAGS; b++)
            if (bank_we[b] && (bank_waddr[b] == '0))
                v0_q[b] <= (v0_q[b] & ~bank_wbe[b]) | (bank_wdata[b] & bank_wbe[b]);
    end

    // Apply mask to read data

    dw_t rraw [NUM_FU][N_RP];

    always_comb begin : read_data
        for (int fu = 0; fu < NUM_FU; fu++) begin
            for (int p = 0; p < N_RP; p++)
                rraw[fu][p] = bank_rdata[bank_of(rreq[fu][p].bank)][p];

            // vs1
            rdata1_o[fu] = rraw[fu][RP_VS1];
            if (!decoded_req[fu].is_reduction && !decoded_req[fu].is_mask) begin
                rdata1_o[fu] = row_slice(rraw[fu][RP_VS1], decoded_req[fu].sh_vs1, issue_frag[fu].sel_vs1) &
                               active_elements_mask(decoded_req[fu], decoded_req[fu].eew_vs1,
                                                    issue_frag[fu].elem_base, issue_frag[fu].elements);
            end
            // vs2
            rdata2_o[fu] = row_slice(rraw[fu][RP_VS2], decoded_req[fu].sh_vs2, issue_frag[fu].sel_vs2);
            if (!decoded_req[fu].is_mask) begin
                rdata2_o[fu] &= active_elements_mask(decoded_req[fu], decoded_req[fu].eew_vs2,
                                                     issue_frag[fu].elem_base, issue_frag[fu].elements);
            end
            // vs3/vd
            rdata_vd_o[fu] = rraw[fu][RP_VD];
        end
    end

`ifndef SYNTHESIS
    // Flat view of the banks for the testbenches: dut.i_vregfile.vreg[reg][frag]
    logic [NRVREG-1:0][NUM_FRAGS-1:0][DW-1:0] vreg;

    always_comb begin
        for (int r = 0; r < NRVREG; r++)
            for (int b = 0; b < NUM_FRAGS; b++)
                vreg[r][b] = i_vregfile_mem.mem_q[b][r];
    end

    // v0 shadow must match v0 in the banks
    assert property (@(posedge clk_i) disable iff (!rst_ni) (v0_q === vreg[0]))
        else $error("VRF v0 shadow differs from v0");

    ///////////////////
    // X detection   //
    ///////////////////

    // Each check covers only the bits that are actually consumed, so an unused
    // operand, a stale tail or a byte that is not written cannot trigger it.

    // Is global element g in the body of this step (same rule as write_payload)?
    function automatic logic in_step_body(input vpu_decoded_t req, input dispatch_sideband_t frag,
                                          input vl_t g);
        vl_t vl_eff = req.is_reduction ? vl_t'(1) : req.vl;
        return (g >= req.vstart) && (g < vl_eff) &&
               (g >= frag.elem_base) && (g < frag.elem_base + frag.elements);
    endfunction

    // Bits of the vd row that belong to the body of this step
    function automatic dw_t vd_body_bits(input vpu_decoded_t req, input dispatch_sideband_t frag);
        dw_t                   m        = '0;
        logic                  bitcount = is_bitcount(req.is_mask, req.instr_enum);
        logic [1:0]            lg_bpe   = get_eew_log2_bytes(req.eew_vd);
        logic [LOG2_EPF_W-1:0] lg_epf   = wr_lg_epf(req);
        vl_t                   row_g0   = (frag.elem_base >> lg_epf) << lg_epf;
        if (bitcount) begin
            for (int i = 0; i < DW; i++)
                if (in_step_body(req, frag, row_g0 + vl_t'(i))) m[i] = 1'b1;
        end else begin
            for (int b = 0; b < DW/8; b++)
                if (in_step_body(req, frag, row_g0 + (vl_t'(b) >> lg_bpe))) m[8*b +: 8] = 8'hFF;
        end
        return m;
    endfunction

    // Bits of v0_frag that a write consults (masked, body of this step)
    function automatic dw_t v0_used_bits(input vpu_decoded_t req, input dispatch_sideband_t frag);
        dw_t                   m        = '0;
        logic                  bitcount = is_bitcount(req.is_mask, req.instr_enum);
        logic [1:0]            lg_bpe   = get_eew_log2_bytes(req.eew_vd);
        logic [LOG2_EPF_W-1:0] lg_epf   = wr_lg_epf(req);
        vl_t                   row_g0   = (frag.elem_base >> lg_epf) << lg_epf;
        vl_t                   g;
        if (req.vm || (req.is_reduction && !bitcount)) return m;
        if ((req.vstart >= req.vl) && (req.instr_enum != VMVNRR_V) && (req.instr_enum != VMV_XS)) return m;
        if (bitcount) begin
            for (int i = 0; i < DW; i++) begin
                g = row_g0 + vl_t'(i);
                if (in_step_body(req, frag, g)) m[g[LOG2_DW-1:0]] = 1'b1;
            end
        end else begin
            for (int b = 0; b < DW/8; b++) begin
                g = row_g0 + (vl_t'(b) >> lg_bpe);
                if (in_step_body(req, frag, g)) m[g[LOG2_DW-1:0]] = 1'b1;
            end
        end
        return m;
    endfunction

    // Bits of rdata1_o the FU consumes: element 0 for a reduction's scalar vs1,
    // the whole (already element-masked) word otherwise
    function automatic dw_t rd1_used_bits(input vpu_decoded_t req);
        if (req.is_reduction && !req.is_mask)
            return dw_t'((64'(1) << get_eew_bits(req.eew_vs1)) - 1);
        return '1;
    endfunction

    localparam string FU_NAME [NUM_FU] = '{"VALU", "VLSU", "VSLD"};

    for (genvar fu = 0; fu < NUM_FU; fu++) begin : gen_x_asserts

        assert property (@(posedge clk_i) disable iff (!rst_ni)
            (rf_re[fu] && decoded_req[fu].uses_vs1) |->
                !$isunknown(rdata1_o[fu] & rd1_used_bits(decoded_req[fu])))
            else $error("VRF %s: X on rdata1_o (v%0d row %0d): %h", FU_NAME[fu],
                        raddr1[fu], issue_frag[fu].row_vs1, rdata1_o[fu]);

        assert property (@(posedge clk_i) disable iff (!rst_ni)
            (rf_re[fu] && decoded_req[fu].uses_vs2) |-> !$isunknown(rdata2_o[fu]))
            else $error("VRF %s: X on rdata2_o (v%0d row %0d): %h", FU_NAME[fu],
                        raddr2[fu], issue_frag[fu].row_vs2, rdata2_o[fu]);

        assert property (@(posedge clk_i) disable iff (!rst_ni)
            (rf_re[fu] && decoded_req[fu].uses_vd_src) |->
                !$isunknown(rdata_vd_o[fu] & vd_body_bits(decoded_req[fu], issue_frag[fu])))
            else $error("VRF %s: X on rdata_vd_o body (v%0d row %0d): %h", FU_NAME[fu],
                        vd[fu], issue_frag[fu].row_vd, rdata_vd_o[fu]);

        assert property (@(posedge clk_i) disable iff (!rst_ni)
            wreq[fu].valid |-> !$isunknown(wpayload[fu].wbe))
            else $error("VRF %s: X on write enable (v%0d row %0d): wbe=%h", FU_NAME[fu],
                        vd[fu], res_frag[fu].row_vd, wpayload[fu].wbe);

        assert property (@(posedge clk_i) disable iff (!rst_ni)
            wreq[fu].valid |-> !$isunknown(wpayload[fu].wdata & wpayload[fu].wbe))
            else $error("VRF %s: X in written bits of wdata_i (v%0d row %0d): wdata_i=%h wbe=%h",
                        FU_NAME[fu], vd[fu], res_frag[fu].row_vd, wdata_i[fu], wpayload[fu].wbe);

        assert property (@(posedge clk_i) disable iff (!rst_ni)
            wreq[fu].valid |->
                !$isunknown(v0_frag_wr[fu] & v0_used_bits(decoded_req[fu], res_frag[fu])))
            else $error("VRF %s: X in the v0_q mask bits of a masked write (v%0d row %0d): v0=%h",
                        FU_NAME[fu], vd[fu], res_frag[fu].row_vd, v0_frag_wr[fu]);
    end

    // A bank is accessed by one FU at a time: the port muxes rely on it
    logic [NUM_FRAGS-1:0][NUM_FU-1:0] bank_rd_fus, bank_wr_fus;

    always_comb begin
        bank_rd_fus = '0;
        bank_wr_fus = '0;
        for (int b = 0; b < NUM_FRAGS; b++) begin
            for (int fu = 0; fu < NUM_FU; fu++) begin
                for (int p = 0; p < N_RP; p++)
                    if (rreq[fu][p].valid && hits_bank(rreq[fu][p].bank, b)) bank_rd_fus[b][fu] = 1'b1;
                if (wreq[fu].valid && hits_bank(wreq[fu].bank, b)) bank_wr_fus[b][fu] = 1'b1;
            end
        end
    end

    for (genvar b = 0; b < NUM_FRAGS; b++) begin : gen_bank_asserts
        assert property (@(posedge clk_i) disable iff (!rst_ni) $onehot0(bank_rd_fus[b]))
            else $error("VRF bank %0d read by more than one FU (fus=%b)", b, bank_rd_fus[b]);
        assert property (@(posedge clk_i) disable iff (!rst_ni) $onehot0(bank_wr_fus[b]))
            else $error("VRF bank %0d written by more than one FU (fus=%b)", b, bank_wr_fus[b]);
    end
`endif

endmodule
