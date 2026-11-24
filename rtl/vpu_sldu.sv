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
    logic       req_valid, result_valid; 
    vl_t        elem_base;
    vl_t        next_frag;
    vl_t        iter_vl;
    vec_instr_e instr;
    logic       vm;
    sew_e       sew;
    vl_t        csr_vl, vstart;
    logic       is_reduction, is_mask;

    assign req_valid    = if_exe_wrapper.wrapper_exe_instr_valid;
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

    dw_t                   active_undr_mask_pol; // active under mask policy application: vs2 & (vm | v0)
    dw_t                   active_bit_vl;        // [iter_vl:0] bits set
    vl_t                   count_carried_q;      // count carried from the previous step
    logic [31:0]           first_in;             // carried index, all ones while none found
    logic                  ffs_hit;
    logic [$clog2(DW)-1:0] ffs_idx;              // find first set, lowest active set bit in row               
    logic [DW_B-1:0]       viota_hits;            
    vl_t                   mval [DW_B];          // value of vd element elem_base + e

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
            if (active_undr_mask_pol[b] & active_bit_vl[b]) ffs_idx = $clog2(DW)'(b);  

        // viota/vid
        viota_hits       = active_undr_mask_pol[elem_base[$clog2(DW)-1:0] +: DW_B] & active_bit_vl[DW_B-1:0];
        precount_in_frag = '0;
        for (int e = 0; e < DW_B; e++) begin
            mval[e]      = (instr == VID_V) ? (elem_base | vl_t'(e))                       // elem_base + e 
                                            : (count_carried_q + vl_t'(precount_in_frag));  
            precount_in_frag += viota_hits[e];      

        end
    end

    ////////////////
    // Reductions //
    ////////////////

    logic              red_signed, red_min, red_wide, red_sext;
    logic [DW/8-1:0]   red_elem_on;        // elem e takes part (e < iter_vl)
    logic [31:0]       red_init;           // vs1[0] on the first step, acc_q after
    logic [31:0]       red_out_mask;       // SEW bits, 2*SEW for the widening sum
    logic [31:0]       red_neutral;        // value of an inactive lane (low SEW bits used)
    dw_t               red_x;              // op_s2_i with inactive lanes set to red_neutral
    dw_t               red_mm, red_logic;  // min/max and logic trees, folded in place
    logic [31:0]       red_sum, red_mm_out, red_logic_out, red_result;

    function automatic logic [31:0] red_logic_op(input logic [31:0] a, b, input vec_instr_e i);
        unique case (i)
            VREDAND_VS: return a & b;
            VREDOR_VS:  return a | b;
            default:    return a ^ b;
        endcase
    endfunction

    function automatic logic [31:0] red_ext(input logic [31:0] v, input sew_e s, input logic sgn);
        unique case (s)
            SEW_8:   return {{24{sgn & v[7]}},  v[7:0]};
            SEW_16:  return {{16{sgn & v[15]}}, v[15:0]};
            default: return v;
        endcase
    endfunction

    always_comb begin : reduction_unit
        automatic logic [31:0] smin;           // most negative value at SEW
        automatic logic [15:0] sum8;           // SEW=8 sum: 16 bits cover vwredsum
        automatic logic [32:0] mm_a, mm_b;     // min/max operands, sign bit on top
        automatic logic        mm_gt;          // max/min share one comparator: min keeps a
                                               // exactly when max would keep b
        automatic logic [31:0] init_x, tree_x; // final min/max operands, extended from SEW

        red_signed = instr inside {VREDMAX_VS, VREDMIN_VS};
        red_min    = instr inside {VREDMIN_VS, VREDMINU_VS};
        red_wide   = instr inside {VWREDSUM_VS, VWREDSUMU_VS};
        red_sext   = red_wide && if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded.vs2_sext;

        unique case (sew)
            SEW_8:   begin smin = 32'h0000_0080; red_out_mask = red_wide ? 32'h0000_FFFF : 32'h0000_00FF; end
            SEW_16:  begin smin = 32'h0000_8000; red_out_mask = red_wide ? 32'hFFFF_FFFF : 32'h0000_FFFF; end
            default: begin smin = 32'h8000_0000; red_out_mask = 32'hFFFF_FFFF;                           end
        endcase
        red_init = ((next_frag == 0) ? op_s1[31:0] : acc_q) & red_out_mask;

        // Inactive lanes take the op's neutral value (x OP neutral = x)
        // The register file zeroes them, but 0 is wrong for and/min/minu/max
        // TODO vm=0: also AND with the v0 bits of these elements once dispatch delivers them
        red_elem_on = active_bit_vl[DW/8-1:0];
        unique case (instr)
            VREDAND_VS, VREDMINU_VS: red_neutral = '1;
            VREDMAX_VS:              red_neutral = smin;
            VREDMIN_VS:              red_neutral = ~smin;      // most positive at SEW
            default:                 red_neutral = '0;         // sum, or, xor, maxu
        endcase
        red_x = op_s2_i;
        unique case (sew)
            SEW_8:   for (int e = 0; e < DW/8;  e++) if (!red_elem_on[e]) red_x[e*8  +: 8]  = red_neutral[7:0];
            SEW_16:  for (int e = 0; e < DW/16; e++) if (!red_elem_on[e]) red_x[e*16 +: 16] = red_neutral[15:0];
            default: for (int e = 0; e < DW/32; e++) if (!red_elem_on[e]) red_x[e*32 +: 32] = red_neutral;
        endcase

        // Sum: lanes extended to the result width, one add of all of them
        sum8    = 16'(red_init);
        red_sum = red_init;
        unique case (sew)
            SEW_8: begin
                for (int e = 0; e < DW/8; e++)
                    sum8 += {{8{red_sext & red_x[e*8+7]}}, red_x[e*8 +: 8]};
                red_sum = 32'(sum8);
            end
            SEW_16:  for (int e = 0; e < DW/16; e++) red_sum += {{16{red_sext & red_x[e*16+15]}}, red_x[e*16 +: 16]};
            default: for (int e = 0; e < DW/32; e++) red_sum += red_x[e*32 +: 32];
        endcase

        // Min/max: fold the upper half onto the lower one until a single SEW lane is left
        red_mm = red_x;
        for (int w = DW/2; w >= 8; w = w/2)
            unique case (sew)
                SEW_8: for (int j = 0; j < w/8; j++) begin
                    mm_a  = 33'({red_signed & red_mm[w + j*8 + 7], red_mm[w + j*8 +: 8]});
                    mm_b  = 33'({red_signed & red_mm[j*8 + 7],     red_mm[j*8 +: 8]});
                    mm_gt = $signed(mm_a[8:0]) > $signed(mm_b[8:0]);
                    red_mm[j*8 +: 8] = (mm_gt ^ red_min) ? mm_a[7:0] : mm_b[7:0];
                end
                SEW_16: if (w >= 16) for (int j = 0; j < w/16; j++) begin
                    mm_a  = 33'({red_signed & red_mm[w + j*16 + 15], red_mm[w + j*16 +: 16]});
                    mm_b  = 33'({red_signed & red_mm[j*16 + 15],     red_mm[j*16 +: 16]});
                    mm_gt = $signed(mm_a[16:0]) > $signed(mm_b[16:0]);
                    red_mm[j*16 +: 16] = (mm_gt ^ red_min) ? mm_a[15:0] : mm_b[15:0];
                end
                default: if (w >= 32) for (int j = 0; j < w/32; j++) begin
                    mm_a  = {red_signed & red_mm[w + j*32 + 31], red_mm[w + j*32 +: 32]};
                    mm_b  = {red_signed & red_mm[j*32 + 31],     red_mm[j*32 +: 32]};
                    mm_gt = $signed(mm_a) > $signed(mm_b);
                    red_mm[j*32 +: 32] = (mm_gt ^ red_min) ? mm_a[31:0] : mm_b[31:0];
                end
            endcase

        // Compared it once with the carried value. Both sides are extended from SEW,
        // so one 33-bit comparator is valid for every SEW
        init_x     = red_ext(red_init,     sew, red_signed);
        tree_x     = red_ext(red_mm[31:0], sew, red_signed);
        mm_a       = {red_signed & init_x[31], init_x};
        mm_b       = {red_signed & tree_x[31], tree_x};
        mm_gt      = $signed(mm_a) > $signed(mm_b);
        red_mm_out = (mm_gt ^ red_min) ? mm_a[31:0] : mm_b[31:0];

        // AND/OR/XOR: bitwise, so the halves fold byte by byte down to one SEW lane
        red_logic = red_x;
        for (int w = DW/2; w >= 8; w = w/2)
            if (w >= get_eew_bits(sew))
                for (int j = 0; j < w/8; j++)
                    red_logic[j*8 +: 8] = 8'(red_logic_op(32'(red_logic[w + j*8 +: 8]), 32'(red_logic[j*8 +: 8]), instr));
        red_logic_out = red_logic_op(red_init, red_logic[31:0], instr);

        unique case (instr)
            VREDSUM_VS, VWREDSUM_VS, VWREDSUMU_VS:             red_result = red_sum;
            VREDMAX_VS, VREDMAXU_VS, VREDMIN_VS, VREDMINU_VS:  red_result = red_mm_out;
            default:                                           red_result = red_logic_out;
        endcase
        red_result &= red_out_mask;
    end

    logic [31:0] acc_d;

    always_comb begin
        automatic int sew_bits;
        automatic int bit_index;

        sew_bits = get_eew_bits(sew);
        bit_index = '0;

        acc_d        = '0;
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
                    result_o     = op_s1;   // Relies on merge_write_data for inactive elements handling
                    result_valid = 1'b1;
                end 
                VMVNRR_V:begin
                    result_o = op_s2_i;
                    result_valid = 1'b1;
                end
                VREDSUM_VS, VREDMAXU_VS, VREDMAX_VS, VREDMIN_VS, VREDMINU_VS,
                VREDAND_VS, VREDOR_VS,   VREDXOR_VS,
                VWREDSUMU_VS, VWREDSUM_VS: begin
                    // vd[0] = vs1[0] OP vs2[*]; only element 0 is meaningful, the rest is 0
                    acc_d          = red_result;
                    result_o[31:0] = acc_d;
                    result_valid   = 1'b1;
                end

                // Mask Instructions
                VCPOP_M: begin
                    acc_d          = 32'(count_carried_q + vl_t'($countones(active_undr_mask_pol & active_bit_vl)));
                    result_data  = acc_d;
                    result_valid = 1'b1;
                end
                VFIRST_M: begin
                    acc_d          = (first_in[31] && ffs_hit) ? 32'({elem_base[$bits(vl_t)-1:$clog2(DW)], ffs_idx}) // Row number + bit in row (ffs_idx)
                                                             : first_in;                                             // Already found (!first_in[31]) or not found (!ffs_hit)                       
                    result_data  = acc_d;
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
                    acc_d          = 32'(count_carried_q + vl_t'($countones(viota_hits)));   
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
        else if (red_fire) acc_q <= acc_d;
    end

    // Output to XIF wrapper
    assign if_exe_wrapper.exe_wrapper_recv_instr_ready                             = 1'b1;         
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.result_valid_exec_o   = result_valid; // Instruction finished
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.result_data_exec_o    = result_data;        
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.issue_exec_o.req      = if_exe_wrapper.wrapper_exe_instr_issue.instr_issue.req;
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.issue_exec_o.resp     = if_exe_wrapper.wrapper_exe_instr_issue.instr_issue.resp;
    assign if_exe_wrapper.exe_wrapper_result.xif_fifo_result.issue_exec_o.register = '0;                 

    assign if_exe_wrapper.exe_wrapper_result.instr_decoded                         = if_exe_wrapper.wrapper_exe_instr_issue.instr_decoded;
    assign if_exe_wrapper.exe_wrapper_result.instr_fragment                        = if_exe_wrapper.wrapper_exe_instr_issue.instr_fragment;


endmodule