// Copyright 2026 CEIMM-UPM
// Solderpad Hardware License, Version 2.1, see LICENSE.md for details.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Ane Corral (ane.corral@upm.es)

module simd_controller 
    import vpu_pkg::*; 
    import rvv_instr_pkg::*;
(
    input  logic clk_i,
    input  logic rst_ni,
    input  dw_t  op_s1_i,
    input  dw_t  op_s2_i,
    input  dw_t  op_d_i,
    output dw_t result_o,
    if_xif_exe.exe_unit if_exe_wrapper
);
    vpu_decoded_t vpu_req;
    op_e  lane_operation;
    vl_t  iter_vl;
    sew_e sew;

    logic is_signed; 
    logic carry;    

    assign vpu_req = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded;
    assign iter_vl = if_exe_wrapper.wrapper_exe_instr_issue.instr_fragment.elements; 
    assign sew     = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.eew;

    assign carry = '0; 
    
    dw_t         op_s1;
    logic [31:0] scalar_val;

    always_comb begin :op1_assignation
        op_s1 = '0;
        scalar_val = '0;
        unique case(if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.fmt)
            FMT_OPIVI_CSRRC: begin
                scalar_val = $signed(if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.imm5);
                unique case (vpu_req.eew_vs1)
                    SEW_8:   for (int i = 0; i < $bits(dw_t)/8; i++)  op_s1[i*8  +: 8]  = scalar_val[7:0];
                    SEW_16:  for (int i = 0; i < $bits(dw_t)/16; i++) op_s1[i*16 +: 16] = scalar_val[15:0];
                    default: for (int i = 0; i < $bits(dw_t)/32; i++) op_s1[i*32 +: 32] = scalar_val[31:0];
                endcase
            end
            FMT_OPIVX,
            FMT_OPMVX_CSRRSI: begin
                scalar_val = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.rs1_data;
                unique case (vpu_req.eew_vs1)
                    SEW_8:   for (int i = 0; i < $bits(dw_t)/8; i++)  op_s1[i*8  +: 8]  = scalar_val[7:0];
                    SEW_16:  for (int i = 0; i < $bits(dw_t)/16; i++) op_s1[i*16 +: 16] = scalar_val[15:0];
                    default: for (int i = 0; i < $bits(dw_t)/32; i++) op_s1[i*32 +: 32] = scalar_val[31:0];
                endcase
            end
            default: op_s1 = op_s1_i;
        endcase
    end

    dw_t op_s1_ext, op_s2_ext;
    assign op_s1_ext = ext_op(op_s1,   vpu_req.eew_vs1, vpu_req.sh_vs1, vpu_req.vs1_sext);
    assign op_s2_ext = ext_op(op_s2_i, vpu_req.eew_vs2, vpu_req.sh_vs2, vpu_req.vs2_sext);

    always_comb begin
        unique case (vpu_req.operation)
            OP_VWADDU, OP_VWADD:                             lane_operation = OP_VADD;
            OP_VWSUBU, OP_VWSUB:                             lane_operation = OP_VSUB;
            OP_VWMULU, OP_VWMUL, OP_VWMULSU:                 lane_operation = OP_VMUL;
            OP_VWMACCU, OP_VWMACC, OP_VWMACCSU, OP_VWMACCUS: lane_operation = OP_VMACC;
            OP_VNSRL:                                        lane_operation = OP_VSRL;
            OP_VNSRA:                                        lane_operation = OP_VSRA;
            default:                                         lane_operation = vpu_req.operation;
        endcase
    end

    always_comb begin
        unique case (vpu_req.operation)
            OP_VMIN,
            OP_VMAX,
            OP_VMSLT,
            OP_VMUL, OP_VMULH, OP_VMULHSU, 
            OP_VWADD, OP_VWSUB
            : is_signed = '1;
            default: is_signed = '0;
        endcase
    end
    
    red_acc_t red_acc;
    dw_t      lanes_res;

    localparam int NUM_LANES = VPU_N_IPU;

    logic [NUM_LANES-1:0][31:0] lane_op_s1;
    logic [NUM_LANES-1:0][31:0] lane_op_s2;
    logic [NUM_LANES-1:0][31:0] lane_d;
    logic [NUM_LANES-1:0][31:0] lane_result;
    logic [NUM_LANES-1:0]       lane_result_valid;


    //SIMD Block generation
    genvar i;
    generate
        for (i = 0; i < NUM_LANES; i++) begin : gen_lanes
            vpu_simd_block i_simd_block (
                .clk_i            (clk_i),
                .rst_ni           (rst_ni),
                .operation_i      (lane_operation),
                .operation_valid_i(if_exe_wrapper.wrapper_exe_instr_valid),
                .op_s1_i          (lane_op_s1[i]), 
                .op_s2_i          (lane_op_s2[i]),
                .op_d_i           (lane_d[i]),
                .is_signed_i      (is_signed),
                .carry_i          (carry),
                .sew_i            (sew),
                .result_o         (lane_result[i]),
                .result_valid_o   (lane_result_valid[i])
            );       
        end
    endgenerate

    logic lanes_result_valid; 

    logic [1:0] lg_bytes;
    dw_t        elem_mask;

    assign lg_bytes = get_eew_log2_bytes(sew);

    always_comb begin
        elem_mask = '0;
        for (int b = 0; b < DW/8; b++)
            if ((sew inside {SEW_8, SEW_16, SEW_32}) && (vl_t'(b >> lg_bytes) < iter_vl))
                elem_mask[8*b +: 8] = '1;
    end

    assign lane_op_s1 = op_s1_ext & elem_mask;
    assign lane_op_s2 = op_s2_ext & elem_mask;
    assign lane_d     = op_d_i    & elem_mask;


    always_comb begin
        lanes_result_valid = 1'b1;
        for (int i = 0; i < NUM_LANES; i++) begin
            lanes_result_valid &= lane_result_valid[i];
        end
    end
        
  // Assemble final result
    always_comb begin
        red_acc   = '0;
        result_o  = '0;
        lanes_res = '0;
        //Masked results
        unique case (vpu_req.operation)
            OP_VMSEQ,
            OP_VMSNE,
            OP_VMSLTU,
            OP_VMSLT: begin
                unique case (sew)
                    SEW_8: begin
                        for (int i = 0; i < NUM_LANES; i++) begin
                            result_o[i*4 +: 4] = lane_result[i][3:0];
                        end
                    end
                    SEW_16: begin
                        for (int i = 0; i < NUM_LANES; i++) begin
                            result_o[i*2 +: 2] = lane_result[i][1:0]; 
                        end
                    end
                    default: begin
                        for (int i = 0; i < NUM_LANES; i++) begin
                            result_o[i +: 1] = lane_result[i][0];
                        end
                    end
                endcase
            end
            default: begin
                for (int i = 0; i < NUM_LANES; i++) begin
                    lanes_res[i*32 +: 32] = lane_result[i];
                end
                result_o = vpu_req.is_narrowing ? pack_narrow(lanes_res, vpu_req.eew_vd) : lanes_res;
            end
        endcase
    end

    // Output to XIF wrapper
    assign if_exe_wrapper.exe_wrapper_recv_instr_ready                             = 1'b1;               
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.result_valid_exec_o   = lanes_result_valid; // Instruction finished
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.result_data_exec_o    = '0;                   
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.issue_exec_o.req      = if_exe_wrapper.wrapper_exe_instr_issue.instr_issue.req;
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.issue_exec_o.resp     = if_exe_wrapper.wrapper_exe_instr_issue.instr_issue.resp;
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.issue_exec_o.register = '0;                 

    assign if_exe_wrapper.exe_wrapper_result.instr_decoded = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded;
    assign if_exe_wrapper.exe_wrapper_result.instr_fragment= if_exe_wrapper.wrapper_exe_instr_issue.instr_fragment;

endmodule 

