// Copyright 2026 CEIMM-UPM
// Solderpad Hardware License, Version 2.1, see LICENSE.md for details.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Ane Corral (ane.corral@upm.es)

module vpu_sldu 
    import vpu_pkg::*; 
    import rvv_instr_pkg::*;
(
    input  logic clk_i,
    input  logic rst_ni,
    input  dw_t  op_s1_i,
    input  dw_t  op_s2_i,
    input  dw_t  op_d_i,
    output dw_t  result_o,
    if_xif_exe.exe_unit if_exe_wrapper
);
    logic       req_valid, is_last, result_valid;
    vl_t        elem_base;
    vl_t        next_frag;
    vl_t        iter_vl;
    vec_instr_e instr;
    logic       vm;
    sew_e       sew;
    vl_t        csr_vl, vstart;
    logic       is_reduction, is_mask;

    assign req_valid    = if_exe_wrapper.wrapper_exe_instr_valid;
    assign is_last      = if_exe_wrapper.wrapper_exe_instr_issue.instr_fragment.is_last; 
    assign elem_base    = if_exe_wrapper.wrapper_exe_instr_issue.instr_fragment.elem_base; 
    assign next_frag    = if_exe_wrapper.wrapper_exe_instr_issue.instr_fragment.next_frag; 
    assign iter_vl      = if_exe_wrapper.wrapper_exe_instr_issue.instr_fragment.elements; 
    assign instr        = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.instr_enum;
    assign vm           = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.vm;
    assign is_reduction = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.is_reduction;
    assign is_mask      = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.is_mask;
    assign sew          = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.vtype.vsew;
    assign csr_vl       = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.vl;
    assign vstart       = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.vstart;

    dw_t         op_s1;
    logic [31:0] scalar_val, result_data;
    logic [31:0] acc_q;
    logic        red_fire;

    always_comb begin : op1_assignation
        op_s1 = '0;
        scalar_val = '0;
        unique case (if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.fmt)
            FMT_OPMVV_CSRRS: begin
                scalar_val = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.rs1_data; // vmv.x.s
                op_s1 = op_s1_i;                                                            // vmv.v.v
            end
            FMT_OPIVI_CSRRC,                                                                // vmv.v.i
            FMT_OPIVX,                                                                      // vmv.v.x
            FMT_OPMVX_CSRRSI: begin
                if (if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.fmt == FMT_OPIVI_CSRRC)
                    scalar_val = $signed(if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.imm5);
                else
                    scalar_val = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.rs1_data; 
                    
                unique case (sew)
                    SEW_8:   for (int i = 0; i < $bits(dw_t)/8; i++)  op_s1[i*8 +: 8] = scalar_val[7:0];
                    SEW_16:  for (int i = 0; i < $bits(dw_t)/16; i++) op_s1[i*16 +: 16] = scalar_val[15:0];
                    default: for (int i = 0; i < $bits(dw_t)/32; i++) op_s1[i*32 +: 32] = scalar_val[31:0];
                endcase
            end

            // FMT_OPIVV
            // FMT_OPMVV_CSRRS
            // FMT_OPCFG_CSRRCI
            default: op_s1 = op_s1_i;  // vmv.s.x ? 
        endcase
    end

    localparam int unsigned DW_B = DW / 8;              
    localparam int unsigned DW_BITS = $clog2(DW);

    dw_t                active_undr_mask_pol; // active under mask policy application: vs2 & (vm | v0)
    dw_t                active_bit_vl;        // [iter_vl:0] bits set
    vl_t                count_carried_q;      // count carried from the previous step
    logic [31:0]        first_in;             // carried index, all ones while none found
    logic               ffs_hit;
    logic [DW_BITS-1:0] ffs_idx;              // find first set, lowest active set bit in row               
    logic [DW_B-1:0]    viota_hits;            
    vl_t                mval [DW_B];          // value of vd element elem_base + e

    always_comb begin : mask_unit
        automatic logic [$clog2(DW_B+1)-1:0] precount_in_frag;
        
        active_bit_vl        = ~(dw_t'('1) << iter_vl);
        active_undr_mask_pol = op_s2_i & (op_s1_i | {DW{vm}});        // op_s1_i is v0 (mask)
        count_carried_q      = (next_frag == 0) ? '0 : vl_t'(acc_q);
        first_in             = (next_frag == 0) ? '1 : acc_q;

        // vfirst: priority encoder; so it yields the lowest index
        ffs_hit = |(active_undr_mask_pol & active_bit_vl); 
        ffs_idx = '0;
        for (int b = DW-1; b >= 0; b--)     
            if (active_undr_mask_pol[b] & active_bit_vl[b]) ffs_idx = DW_BITS'(b);  

        // viota/vid
        viota_hits       = active_undr_mask_pol[elem_base[DW_BITS-1:0] +: DW_B] & active_bit_vl[DW_B-1:0];
        precount_in_frag = '0;
        for (int e = 0; e < DW_B; e++) begin
            mval[e]      = (instr == VID_V) ? (elem_base | vl_t'(e))                       // elem_base + e 
                                            : (count_carried_q + vl_t'(precount_in_frag));  
            precount_in_frag += viota_hits[e];      

        end
    end

    logic [31:0] acc;

    always_comb begin
        automatic int sew_bits;
        automatic int bit_index;

        sew_bits = get_eew_bits(sew);
        bit_index = '0;

        acc = '0;
        result_data  = '0;
        result_o     = '0;
        result_valid = '0;
        if (req_valid) begin
            unique case (instr)
                VMV_XS: begin
                    if (vm) begin
                        if (next_frag == 0) begin   
                            unique case (sew)
                                SEW_8: begin
                                    result_data = {{24{op_s2_i[7]}}, op_s2_i[7:0]};
                                end
                                SEW_16: begin
                                    result_data = {{16{op_s2_i[15]}}, op_s2_i[15:0]};
                                end
                                SEW_32: begin
                                    result_data = {op_s2_i[31:0]};
                                end
                                default:;
                            endcase
                        end
                        result_valid = 1'b1;
                    end
                end
                VMV_SX: begin
                    if (vm) begin
                        if (next_frag == 0) begin
                            if (csr_vl != 0 && !(vstart >= csr_vl)) begin
                                unique case (sew)
                                    SEW_8: begin
                                        result_o[7:0] = scalar_val[7:0];
                                    end
                                    SEW_16: begin
                                        result_o[15:0] = scalar_val[15:0];
                                    end
                                    SEW_32: begin
                                        result_o[31:0] = scalar_val[31:0];
                                    end
                                    default:;
                                endcase
                            end 
                        end
                        result_valid = 1'b1;
                    end 
                end
                VMV_VV,
                VMV_VX,
                VMV_VI: begin
                    for (int elem = 0; elem < iter_vl; elem++) begin
                        bit_index   = elem * sew_bits;  
                        unique case (sew)
                            SEW_8:  result_o[bit_index +:  8] = op_s1[bit_index +:  8];
                            SEW_16: result_o[bit_index +: 16] = op_s1[bit_index +: 16];
                            SEW_32: result_o[bit_index +: 32] = op_s1[bit_index +: 32];
                            default: ; 
                        endcase
                    end
                    result_valid = 1'b1;
                end 
                VMVNRR_V:begin
                    result_o = op_s2_i;
                    result_valid = 1'b1;
                end
                VREDSUM_VS,
                VREDMAXU_VS,
                VREDMAX_VS,
                VREDMIN_VS,
                VREDMINU_VS,
                VREDAND_VS,
                VREDOR_VS,
                VREDXOR_VS: begin       
                    // TODO: critical path analysis for reduction instructions
                    // # vd[0] = sum( vs1[0] , vs2[*] )
                    logic is_signed;
                    is_signed = (instr == VREDMAX_VS || instr == VREDMIN_VS) ? 1'b1 : 1'b0;

                    unique case (sew)
                        SEW_8: begin
                            acc[7:0] = (next_frag == 0) ? op_s1[7:0] : acc_q[7:0];
                            for (int e = 0; e < DW/8; e++)
                                if (e < iter_vl) begin 
                                    unique case (instr)
                                        VREDSUM_VS: begin     acc[7:0] += op_s2_i[e*8 +: 8]; 
                                        end
                                        VREDMAXU_VS,
                                        VREDMAX_VS:     acc[7:0] = $signed({acc[7] & is_signed, acc[7:0]}) > $signed({op_s2_i[e*8+7] & is_signed, op_s2_i[e*8 +: 8]}) 
                                                                    ? acc[7:0] : op_s2_i[e*8 +: 8];
                                        VREDMINU_VS,
                                        VREDMIN_VS:     acc[7:0] = $signed({acc[7] & is_signed, acc[7:0]}) <= $signed({op_s2_i[e*8+7] & is_signed, op_s2_i[e*8 +: 8]}) 
                                                                    ? acc[7:0] : op_s2_i[e*8 +: 8];  
                                        VREDAND_VS:     acc[7:0] = acc[7:0] & op_s2_i[e*8 +: 8]; 
                                        VREDOR_VS:      acc[7:0] = acc[7:0] | op_s2_i[e*8 +: 8]; 
                                        VREDXOR_VS:     acc[7:0] = acc[7:0] ^ op_s2_i[e*8 +: 8]; 
                                    endcase
                                end
                        end
                        SEW_16: begin
                            acc[15:0] = (next_frag == 0) ? op_s1[15:0] : acc_q[15:0];
                            for (int e = 0; e < DW/16; e++)
                                if (e < iter_vl) begin
                                    unique case (instr)
                                        VREDSUM_VS:     acc[15:0] += op_s2_i[e*16 +: 16];
                                        VREDMAXU_VS,
                                        VREDMAX_VS:     acc[15:0] = $signed({acc[15] & is_signed, acc[15:0]}) > $signed({op_s2_i[e*16+15] & is_signed, op_s2_i[e*16 +: 16]})
                                                                    ? acc[15:0] : op_s2_i[e*16 +: 16];
                                        VREDMINU_VS,
                                        VREDMIN_VS:     acc[15:0] = $signed({acc[15] & is_signed, acc[15:0]}) <= $signed({op_s2_i[e*16+15] & is_signed, op_s2_i[e*16 +: 16]})
                                                                    ? acc[15:0] : op_s2_i[e*16 +: 16];
                                        VREDAND_VS:     acc[15:0] = acc[15:0] & op_s2_i[e*16 +: 16];
                                        VREDOR_VS:      acc[15:0] = acc[15:0] | op_s2_i[e*16 +: 16];
                                        VREDXOR_VS:     acc[15:0] = acc[15:0] ^ op_s2_i[e*16 +: 16];
                                    endcase
                                end
                        end
                        SEW_32: begin
                            acc = (next_frag == 0) ? op_s1[31:0] : acc_q[31:0];
                            for (int e = 0; e < DW/32; e++)
                                if (e < iter_vl) begin
                                    unique case (instr)
                                        VREDSUM_VS:      acc += op_s2_i[e*32 +: 32];                         
                                        VREDMAXU_VS,
                                        VREDMAX_VS:     acc = $signed({acc[31] & is_signed, acc}) > $signed({op_s2_i[e*32+31] & is_signed, op_s2_i[e*32 +: 32]})
                                                               ? acc : op_s2_i[e*32 +: 32];
                                        VREDMINU_VS,
                                        VREDMIN_VS:     acc = $signed({acc[31] & is_signed, acc}) <= $signed({op_s2_i[e*32+31] & is_signed, op_s2_i[e*32 +: 32]})
                                                               ? acc : op_s2_i[e*32 +: 32];
                                        VREDAND_VS:     acc = acc & op_s2_i[e*32 +: 32];
                                        VREDOR_VS:      acc = acc | op_s2_i[e*32 +: 32];
                                        VREDXOR_VS:     acc = acc ^ op_s2_i[e*32 +: 32];
                                    endcase
                                end
                        end
                        default: ;
                    endcase
                    result_o[31:0] = acc;   // only element 0 (SEW bits) is meaningful; rest is 0
                    result_valid   = 1'b1;
                end
                VWREDSUMU_VS,
                VWREDSUM_VS: begin
                    // vd[0] = vs1[0] (2*SEW) + sum(ext(vs2[*])) (SEW)
                    automatic logic vs2_sext = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.vs2_sext;

                    unique case (sew)
                        SEW_8: begin
                            acc[15:0] = (next_frag == 0) ? op_s1[15:0] : acc_q[15:0];
                            for (int e = 0; e < DW/8; e++)
                                if (e < iter_vl) acc[15:0] += {{8{vs2_sext & op_s2_i[e*8+7]}}, op_s2_i[e*8 +: 8]};
                        end
                        SEW_16: begin
                            acc = (next_frag == 0) ? op_s1[31:0] : acc_q;
                            for (int e = 0; e < DW/16; e++)
                                if (e < iter_vl) acc += {{16{vs2_sext & op_s2_i[e*16+15]}}, op_s2_i[e*16 +: 16]};
                        end
                        default: ;   // SEW=32: illegal (ew_illegal)
                    endcase
                    result_o[31:0] = acc;
                    result_valid   = 1'b1;
                end
                // Mask Instructions
                VCPOP_M: begin
                    acc          = 32'(count_carried_q + vl_t'($countones(active_undr_mask_pol & active_bit_vl)));
                    result_data  = acc;
                    result_valid = 1'b1;
                end
                VFIRST_M: begin
                    acc          = (first_in[31] && ffs_hit) ? 32'({elem_base[$bits(vl_t)-1:DW_BITS], ffs_idx}) // Row number + bit in row (ffs_idx)
                                                             : first_in;                                        // Already found (!first_in[31]) or not found (!ffs_hit)                       
                    result_data  = acc;
                    result_valid = 1'b1;
                    // TODO: handle trap (vstart)
                end
                VIOTA_M,
                VID_V: begin
                    // Mask and tail policy applied in register file
                    unique case (sew)
                        SEW_8:   for (int e = 0; e < DW/8;  e++) result_o[e*8  +: 8]  = 8'(mval[e]);
                        SEW_16:  for (int e = 0; e < DW/16; e++) result_o[e*16 +: 16] = 16'(mval[e]);
                        default: for (int e = 0; e < DW/32; e++) result_o[e*32 +: 32] = 32'(mval[e]);
                    endcase
                    acc          = 32'(count_carried_q + vl_t'($countones(viota_hits)));   
                    result_valid = 1'b1;
                    // TODO: handle trap (vstart)
                end
                // TODO: mask logical instructions
                default: ;
            endcase 
        end
    end


    // Count a step only when the result is accepted, so a  step isn't added twice
    assign red_fire = req_valid && (is_reduction || is_mask) && if_exe_wrapper.wrapper_exe_recv_result_ready;
    
    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni)       acc_q <= '0;
        else if (red_fire) acc_q <= acc;
    end

    // Output to XIF wrapper
    assign if_exe_wrapper.exe_wrapper_recv_instr_ready                             = 1'b1;         // TODO: Ready for new instruction
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.result_valid_exec_o   = result_valid; // Instruction finished
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.result_data_exec_o    = result_data;        
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.issue_exec_o.req      = if_exe_wrapper.wrapper_exe_instr_issue.instr_issue.req;
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.issue_exec_o.resp     = if_exe_wrapper.wrapper_exe_instr_issue.instr_issue.resp;
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.issue_exec_o.register = '0;                 

    assign if_exe_wrapper.exe_wrapper_result.instr_decoded                         = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded;
    assign if_exe_wrapper.exe_wrapper_result.instr_fragment                        = if_exe_wrapper.wrapper_exe_instr_issue.instr_fragment;


endmodule