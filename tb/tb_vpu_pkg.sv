// Copyright 2026 CEIMM-UPM
// Solderpad Hardware License, Version 2.1, see LICENSE.md for details.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Ane Corral (ane.corral@upm.es)

package tb_vpu_pkg;
    import vpu_pkg::*;

    localparam logic [1:0] MOP_UNIT      = 2'b00;
    localparam logic [1:0] MOP_IDX_UNORD = 2'b01;
    localparam logic [1:0] MOP_STRIDED   = 2'b10;
    localparam logic [1:0] MOP_IDX_ORD   = 2'b11;

    // OP-V funct6, integer (OPI*) group
    localparam logic [5:0] F6_VADD      = 6'b000000;
    localparam logic [5:0] F6_VSUB      = 6'b000010;
    localparam logic [5:0] F6_VRSUB     = 6'b000011;
    localparam logic [5:0] F6_VMINU     = 6'b000100;
    localparam logic [5:0] F6_VMIN      = 6'b000101;
    localparam logic [5:0] F6_VMAXU     = 6'b000110;
    localparam logic [5:0] F6_VMAX      = 6'b000111;
    localparam logic [5:0] F6_VAND      = 6'b001001;
    localparam logic [5:0] F6_VOR       = 6'b001010;
    localparam logic [5:0] F6_VXOR      = 6'b001011;
    localparam logic [5:0] F6_VMERGE    = 6'b010111;   // vmerge (vm=0) / vmv.v.* (vm=1, vs2=0)
    localparam logic [5:0] F6_VWXUNARY0 = 6'b010000;   // vmv.x.s (OPMVV, vs1=0)
    localparam logic [5:0] F6_VRXUNARY0 = 6'b010000;   // vmv.s.x (OPMVX, vs2=0)
    localparam logic [5:0] F6_VMUNARY0  = 6'b010100;   // vmsbf/vmsof/vmsif/viota/vid (OPMVV)
    localparam logic [5:0] F6_VSMUL     = 6'b100111;   // vsmul (OPIVV/OPIVX) / vmv<nr>r.v (OPIVI, vm=1)
    localparam logic [5:0] F6_VSLL      = 6'b100101;
    localparam logic [5:0] F6_VSRL      = 6'b101000;
    localparam logic [5:0] F6_VSRA      = 6'b101001;

    // OP-V funct6, single-width integer reductions (OPMVV group)
    localparam logic [5:0] F6_VREDSUM  = 6'b000000;
    localparam logic [5:0] F6_VREDAND  = 6'b000001;
    localparam logic [5:0] F6_VREDOR   = 6'b000010;
    localparam logic [5:0] F6_VREDXOR  = 6'b000011;
    localparam logic [5:0] F6_VREDMINU = 6'b000100;
    localparam logic [5:0] F6_VREDMIN  = 6'b000101;
    localparam logic [5:0] F6_VREDMAXU = 6'b000110;
    localparam logic [5:0] F6_VREDMAX  = 6'b000111;

    // OP-V funct6, widening integer reductions (OPIVV group)
    localparam logic [5:0] F6_VWREDSUMU = 6'b110000;
    localparam logic [5:0] F6_VWREDSUM  = 6'b110001;

    // OP-V funct6, single-width integer multiply-add (OPMVV / OPMVX group)
    localparam logic [5:0] F6_VMADD    = 6'b101001;
    localparam logic [5:0] F6_VNMSUB   = 6'b101011;
    localparam logic [5:0] F6_VMACC    = 6'b101101;
    localparam logic [5:0] F6_VNMSAC   = 6'b101111;

    // OP-V funct6, single-width integer multiply (OPMVV / OPMVX group)
    localparam logic [5:0] F6_VMULHU   = 6'b100100;
    localparam logic [5:0] F6_VMUL     = 6'b100101;
    localparam logic [5:0] F6_VMULHSU  = 6'b100110;
    localparam logic [5:0] F6_VMULH    = 6'b100111;

    // OP-V funct6, widening integer add/subtract (OPMVV / OPMVX group)
    localparam logic [5:0] F6_VWADDU   = 6'b110000;
    localparam logic [5:0] F6_VWADD    = 6'b110001;
    localparam logic [5:0] F6_VWSUBU   = 6'b110010;
    localparam logic [5:0] F6_VWSUB    = 6'b110011;
    localparam logic [5:0] F6_VWADDU_W = 6'b110100;
    localparam logic [5:0] F6_VWADD_W  = 6'b110101;
    localparam logic [5:0] F6_VWSUBU_W = 6'b110110;
    localparam logic [5:0] F6_VWSUB_W  = 6'b110111;

    // OP-V funct6, widening integer multiply (OPMVV / OPMVX group)
    localparam logic [5:0] F6_VWMULU   = 6'b111000;
    localparam logic [5:0] F6_VWMULSU  = 6'b111010;
    localparam logic [5:0] F6_VWMUL    = 6'b111011;

    // OP-V funct6, widening integer multiply-add (OPMVV / OPMVX group)
    localparam logic [5:0] F6_VWMACCU  = 6'b111100;
    localparam logic [5:0] F6_VWMACC   = 6'b111101;
    localparam logic [5:0] F6_VWMACCUS = 6'b111110;   // .vx only
    localparam logic [5:0] F6_VWMACCSU = 6'b111111;

    // One load/store test point
    typedef struct {
        int sew;        
        int lmul_log2;  
        int eew;     
        int vd;         
        int avl;        
    } vtb_lsu_case_t;

    // ---------------------------------------------------------------------------
    // Field encodings
    // ---------------------------------------------------------------------------
    function automatic logic [2:0] vtb_sew_enc(input int sew);
        case (sew)
        8:  return 3'b000;
        16: return 3'b001;
        32: return 3'b010;
        default: $fatal(1, "vtb_sew_enc: bad SEW %0d", sew);
        endcase
    endfunction

    function automatic logic [2:0] vtb_lmul_enc(input int lmul_log2);
        case (lmul_log2)
        0: return 3'b000;
        1: return 3'b001;
        2: return 3'b010;
        3: return 3'b011;
        -1: return 3'b111;
        -2: return 3'b110;
        -3: return 3'b101;
        default: $fatal(1, "vtb_lmul_enc: bad log2(LMUL) %0d", lmul_log2);
        endcase 
    endfunction

    // 'width' field of vector loads/stores (EEW)
    function automatic logic [2:0] vtb_width_enc(input int eew);
        case (eew)
        8:  return 3'b000;
        16: return 3'b101;
        32: return 3'b110;
        default: $fatal(1, "vtb_width_enc: bad EEW %0d", eew);
        endcase
    endfunction

    // ---------------------------------------------------------------------------
    // LMUL / EMUL / VLMAX arithmetic
    // ---------------------------------------------------------------------------
    function automatic int vtb_lmul_x8(input int lmul_log2);
        return (lmul_log2 >= 0) ? (8 << lmul_log2) : (8 >> (-lmul_log2));
    endfunction

    // vtype legal for this implementation?  (SEW <= LMUL*ELEN)
    function automatic bit vtb_vtype_legal(input int sew, input int lmul_log2, input int elen);
        return (sew <= elen) && (sew * 8 <= elen * vtb_lmul_x8(lmul_log2));
    endfunction

    // EMUL = (EEW/SEW)*LMUL. Legal only if it is an exact value in [1/8, 8]
    function automatic bit vtb_emul_legal(input int sew, input int lmul_log2, input int eew);
        int num;
        num = vtb_lmul_x8(lmul_log2) * eew;
        if (num % sew) return 1'b0;
        return (num / sew >= 1) && (num / sew <= 64);
    endfunction

    function automatic int vtb_emul_x8(input int sew, input int lmul_log2, input int eew);
        return (vtb_lmul_x8(lmul_log2) * eew) / sew;
    endfunction

    // Number of vector registers occupied by a group with this EMUL
    function automatic int vtb_emul_regs(input int emul_x8);
        return (emul_x8 < 8) ? 1 : (emul_x8 / 8);
    endfunction

    // Register group must be aligned to its size
    function automatic bit vtb_vreg_aligned(input int vreg, input int emul_x8);
        return (vreg % vtb_emul_regs(emul_x8)) == 0;
    endfunction

    function automatic int vtb_vlmax(input int vlen, input int sew, input int lmul_log2);
        return (vlen * vtb_lmul_x8(lmul_log2)) / (8 * sew);
    endfunction

    // vl returned by vsetvl{i} for a given AVL. 
    function automatic int vtb_expected_vl(input int unsigned avl, input int vlmax);
        if (avl <= vlmax)          return avl;
        else if (avl >= 2 * vlmax) return vlmax;
        else                       return (avl + 1) / 2;
    endfunction

    // ---------------------------------------------------------------------------
    // Expected-value helpers
    // ---------------------------------------------------------------------------
 
    // Keep the lower 'bits' bits
    function automatic logic [31:0] vtb_trunc(input logic [31:0] v, input int bits);
        return (bits >= 32) ? v : (v & ((32'd1 << bits) - 31'd1));
    endfunction
 
    // Element written by vmv.v.x / vadd.vx ...: XLEN=32 scalar, sign-extended
    // if SEW > XLEN, truncated to SEW bits if SEW < XLEN
    function automatic logic [31:0] vtb_elem_from_x(input logic [31:0] rs1, input int sew);
        return vtb_trunc({{32{rs1[31]}}, rs1}, sew);
    endfunction
 
    // Element written by vmv.v.i / vadd.vi ...: simm5 sign-extended to SEW bits
    function automatic logic [31:0] vtb_elem_from_simm5(input logic [4:0] simm5, input int sew);
        return vtb_trunc({{27{simm5[4]}}, simm5}, sew);
    endfunction

    // SEW-bit element sign-extended to 32 bits (for signed comparisons)
    function automatic logic signed [31:0] vtb_sext(input logic [31:0] elem, input int sew);
        return $signed(vtb_x_from_elem(elem, sew));
    endfunction

    // One step of a single-width integer reduction: acc OP elem, result truncated to SEW
    function automatic logic [31:0] vtb_red_step(input rvv_instr_pkg::vec_instr_e instr,
                                                 input logic [31:0] acc,
                                                 input logic [31:0] elem,
                                                 input int sew);
        logic [31:0] a = vtb_trunc(acc, sew);
        logic [31:0] e = vtb_trunc(elem, sew);
        case (instr)
            rvv_instr_pkg::VREDSUM_VS:  return vtb_trunc(a + e, sew);
            rvv_instr_pkg::VREDAND_VS:  return a & e;
            rvv_instr_pkg::VREDOR_VS:   return a | e;
            rvv_instr_pkg::VREDXOR_VS:  return a ^ e;
            rvv_instr_pkg::VREDMINU_VS: return (e < a) ? e : a;
            rvv_instr_pkg::VREDMAXU_VS: return (e > a) ? e : a;
            rvv_instr_pkg::VREDMIN_VS:  return (vtb_sext(e, sew) < vtb_sext(a, sew)) ? e : a;
            rvv_instr_pkg::VREDMAX_VS:  return (vtb_sext(e, sew) > vtb_sext(a, sew)) ? e : a;
            default: $fatal(1, "vtb_red_step: instruction %s not supported", instr.name());
        endcase
    endfunction

    // One step of a widening integer reduction (RVV 14.2): acc (2*SEW) + ext(elem) (SEW),
    // result truncated to 2*SEW.
    function automatic logic [31:0] vtb_wred_step(input rvv_instr_pkg::vec_instr_e instr,
                                                  input logic [31:0] acc,
                                                  input logic [31:0] elem,
                                                  input int sew);
        int          w = 2 * sew;
        logic [31:0] e;
        case (instr)
            rvv_instr_pkg::VWREDSUMU_VS: e = vtb_trunc(elem, sew);
            rvv_instr_pkg::VWREDSUM_VS:  e = vtb_trunc(32'(vtb_sext(elem, sew)), w);
            default: $fatal(1, "vtb_wred_step: instruction %s not supported", instr.name());
        endcase
        return vtb_trunc(vtb_trunc(acc, w) + e, w);
    endfunction

    // One element of an OPI* integer arithmetic/logic/shift/min-max op, result truncated to SEW.
    //   op1 : vs1[i] (.vv), the SEW-truncated rs1 (.vx) or the sign-extended simm5 (.vi);
    //   vs2 : vs2[i]
    //   vsub : vs2 - op1        vrsub : op1 - vs2
    //   shifts : vs2 shifted by the low log2(SEW) bits of op1 (for .vi the immediate is an
    //            unsigned uimm5, but its low log2(SEW) <= 5 bits equal those of sext(simm5))
    //   vmv.v.* : op1 (vs2 ignored)
    function automatic logic [31:0] vtb_opi_elem(input rvv_instr_pkg::vec_instr_e instr,
                                                 input logic [31:0] op1,
                                                 input logic [31:0] vs2,
                                                 input int sew);
        logic [31:0] a  = vtb_trunc(op1, sew);
        logic [31:0] b  = vtb_trunc(vs2, sew);
        int          sh = int'(a & 32'(sew - 1));       // sew is a power of 2
        case (instr)
            rvv_instr_pkg::VADD_VV,  rvv_instr_pkg::VADD_VX,  rvv_instr_pkg::VADD_VI:  return vtb_trunc(b + a, sew);
            rvv_instr_pkg::VSUB_VV,  rvv_instr_pkg::VSUB_VX:                           return vtb_trunc(b - a, sew);
            rvv_instr_pkg::VRSUB_VX, rvv_instr_pkg::VRSUB_VI:                          return vtb_trunc(a - b, sew);
            rvv_instr_pkg::VAND_VV,  rvv_instr_pkg::VAND_VX,  rvv_instr_pkg::VAND_VI:  return b & a;
            rvv_instr_pkg::VOR_VV,   rvv_instr_pkg::VOR_VX,   rvv_instr_pkg::VOR_VI:   return b | a;
            rvv_instr_pkg::VXOR_VV,  rvv_instr_pkg::VXOR_VX,  rvv_instr_pkg::VXOR_VI:  return b ^ a;
            rvv_instr_pkg::VSLL_VV,  rvv_instr_pkg::VSLL_VX,  rvv_instr_pkg::VSLL_VI:  return vtb_trunc(b << sh, sew);
            rvv_instr_pkg::VSRL_VV,  rvv_instr_pkg::VSRL_VX,  rvv_instr_pkg::VSRL_VI:  return b >> sh;
            rvv_instr_pkg::VSRA_VV,  rvv_instr_pkg::VSRA_VX,  rvv_instr_pkg::VSRA_VI:
                return vtb_trunc(32'(vtb_sext(b, sew) >>> sh), sew);
            rvv_instr_pkg::VMINU_VV, rvv_instr_pkg::VMINU_VX: return (a < b) ? a : b;
            rvv_instr_pkg::VMAXU_VV, rvv_instr_pkg::VMAXU_VX: return (a > b) ? a : b;
            rvv_instr_pkg::VMIN_VV,  rvv_instr_pkg::VMIN_VX:
                return (vtb_sext(a, sew) < vtb_sext(b, sew)) ? a : b;
            rvv_instr_pkg::VMAX_VV,  rvv_instr_pkg::VMAX_VX:
                return (vtb_sext(a, sew) > vtb_sext(b, sew)) ? a : b;
            rvv_instr_pkg::VMV_VV,   rvv_instr_pkg::VMV_VX,   rvv_instr_pkg::VMV_VI:   return a;
            default: $fatal(1, "vtb_opi_elem: instruction %s not supported", instr.name());
        endcase
    endfunction


    // One element of a single-width integer multiply-add, result truncated to SEW.
    //   vd_old : previous vd[i];  op1 : vs1[i] (.vv) or the SEW-truncated scalar (.vx);
    //   vs2    : vs2[i]
    //   vmacc  : vd = +(op1 * vs2) + vd      vnmsac : vd = -(op1 * vs2) + vd
    //   vmadd  : vd = +(op1 * vd)  + vs2     vnmsub : vd = -(op1 * vd)  + vs2     (RVV 11.13)
    // Only the low SEW bits of the product are kept, so signedness does not matter.
    function automatic logic [31:0] vtb_mac_elem(input rvv_instr_pkg::vec_instr_e instr,
                                                 input logic [31:0] vd_old,
                                                 input logic [31:0] op1,
                                                 input logic [31:0] vs2,
                                                 input int sew);
        logic [31:0] d = vtb_trunc(vd_old, sew);
        logic [31:0] a = vtb_trunc(op1, sew);
        logic [31:0] b = vtb_trunc(vs2, sew);
        case (instr)
            rvv_instr_pkg::VMACC_VV,  rvv_instr_pkg::VMACC_VX:  return vtb_trunc( (a * b) + d, sew);
            rvv_instr_pkg::VNMSAC_VV, rvv_instr_pkg::VNMSAC_VX: return vtb_trunc(-(a * b) + d, sew);
            rvv_instr_pkg::VMADD_VV,  rvv_instr_pkg::VMADD_VX:  return vtb_trunc( (a * d) + b, sew);
            rvv_instr_pkg::VNMSUB_VV, rvv_instr_pkg::VNMSUB_VX: return vtb_trunc(-(a * d) + b, sew);
            default: $fatal(1, "vtb_mac_elem: instruction %s not supported", instr.name());
        endcase
    endfunction

    // One element of a single-width integer multiply (RVV 11.10), SEW bits.
    //   op1 : vs1[i] (.vv) or the SEW-truncated scalar (.vx);  vs2 : vs2[i]
    //   vmul    : low  SEW bits of  vs2 * op1
    //   vmulh   : high SEW bits of  signed(vs2)   * signed(op1)
    //   vmulhu  : high SEW bits of  unsigned(vs2) * unsigned(op1)
    //   vmulhsu : high SEW bits of  signed(vs2)   * unsigned(op1)
    // The 2*SEW-bit product needs a 64-bit intermediate for SEW = 32 (elements stay 32-bit).
    function automatic logic [31:0] vtb_mul_elem(input rvv_instr_pkg::vec_instr_e instr,
                                                 input logic [31:0] op1,
                                                 input logic [31:0] vs2,
                                                 input int sew);
        logic [31:0]        a   = vtb_trunc(op1, sew);
        logic [31:0]        b   = vtb_trunc(vs2, sew);
        logic signed [63:0] sa  = vtb_sext(a, sew);        // sign-extended to 64 bits
        logic signed [63:0] sb  = vtb_sext(b, sew);
        logic signed [63:0] ua  = {32'd0, a};              // zero-extended, still positive
        logic        [63:0] up  = {32'd0, a} * {32'd0, b};
        logic signed [63:0] sp;
        case (instr)
            rvv_instr_pkg::VMUL_VV,    rvv_instr_pkg::VMUL_VX:    return vtb_trunc(a * b, sew);
            rvv_instr_pkg::VMULHU_VV,  rvv_instr_pkg::VMULHU_VX:  return vtb_trunc(32'(up >> sew), sew);
            rvv_instr_pkg::VMULH_VV,   rvv_instr_pkg::VMULH_VX:   begin
                sp = sb * sa;
                return vtb_trunc(32'(sp >>> sew), sew);
            end
            rvv_instr_pkg::VMULHSU_VV, rvv_instr_pkg::VMULHSU_VX: begin
                sp = sb * ua;
                return vtb_trunc(32'(sp >>> sew), sew);
            end
            default: $fatal(1, "vtb_mul_elem: instruction %s not supported", instr.name());
        endcase
    endfunction

    // One element of a widening integer add/subtract (RVV 11.2), 2*SEW bits.
    //   op1 : vs1[i] (.vv/.wv) or the scalar (.vx/.wx), SEW bits;  vs2 : vs2[i]
    //   .vv/.vx : 2*SEW = ext(vs2) +/- ext(op1)     (vs2 is SEW bits)
    //   .wv/.wx : 2*SEW =     vs2  +/- ext(op1)     (vs2 is already 2*SEW bits)
    //   vwadd/vwsub sign-extend the SEW operands, vwaddu/vwsubu zero-extend them.
    // 'sew' is the narrow SEW (8 or 16); the result is truncated to 2*SEW.
    function automatic logic [31:0] vtb_wadd_elem(input rvv_instr_pkg::vec_instr_e instr,
                                                  input logic [31:0] op1,
                                                  input logic [31:0] vs2,
                                                  input int sew);
        import rvv_instr_pkg::*;
        int          w    = 2 * sew;
        bit          sgn  = instr inside {VWADD_VV, VWADD_VX, VWADD_WV, VWADD_WX,
                                          VWSUB_VV, VWSUB_VX, VWSUB_WV, VWSUB_WX};
        bit          wide = instr inside {VWADDU_WV, VWADDU_WX, VWADD_WV, VWADD_WX,
                                          VWSUBU_WV, VWSUBU_WX, VWSUB_WV, VWSUB_WX};
        logic [31:0] a, b;
        a = sgn ? vtb_trunc(32'(vtb_sext(op1, sew)), w) : vtb_trunc(op1, sew);
        if (wide) b = vtb_trunc(vs2, w);
        else      b = sgn ? vtb_trunc(32'(vtb_sext(vs2, sew)), w) : vtb_trunc(vs2, sew);
        case (instr)
            VWADDU_VV, VWADDU_VX, VWADD_VV, VWADD_VX,
            VWADDU_WV, VWADDU_WX, VWADD_WV, VWADD_WX: return vtb_trunc(b + a, w);
            VWSUBU_VV, VWSUBU_VX, VWSUB_VV, VWSUB_VX,
            VWSUBU_WV, VWSUBU_WX, VWSUB_WV, VWSUB_WX: return vtb_trunc(b - a, w);
            default: $fatal(1, "vtb_wadd_elem: instruction %s not supported", instr.name());
        endcase
    endfunction

    // One element of a widening integer multiply (RVV 11.12), 2*SEW bits.
    //   op1 : vs1[i] (.vv) or the scalar (.vx), SEW bits;  vs2 : vs2[i], SEW bits
    //   vwmulu  : vd = unsigned(vs2) * unsigned(op1)
    //   vwmul   : vd = signed(vs2)   * signed(op1)
    //   vwmulsu : vd = signed(vs2)   * unsigned(op1)
    // 'sew' is the narrow SEW (8 or 16); the 2*SEW product fits in 32 bits.
    function automatic logic [31:0] vtb_wmul_elem(input rvv_instr_pkg::vec_instr_e instr,
                                                  input logic [31:0] op1,
                                                  input logic [31:0] vs2,
                                                  input int sew);
        import rvv_instr_pkg::*;
        int          w     = 2 * sew;
        bit          sgn_a = instr inside {VWMUL_VV, VWMUL_VX};
        bit          sgn_b = instr inside {VWMUL_VV, VWMUL_VX, VWMULSU_VV, VWMULSU_VX};
        logic [31:0] a, b;
        if (!(instr inside {VWMULU_VV, VWMULU_VX, VWMUL_VV, VWMUL_VX, VWMULSU_VV, VWMULSU_VX}))
            $fatal(1, "vtb_wmul_elem: instruction %s not supported", instr.name());
        a = sgn_a ? 32'(vtb_sext(op1, sew)) : vtb_trunc(op1, sew);
        b = sgn_b ? 32'(vtb_sext(vs2, sew)) : vtb_trunc(vs2, sew);
        return vtb_trunc(a * b, w);
    endfunction

    // One element of a widening integer multiply-add (RVV 11.14), 2*SEW bits.
    //   vd_old : previous vd[i] (2*SEW);  op1 : vs1[i] (.vv) or the scalar (.vx), SEW bits;
    //   vs2    : vs2[i], SEW bits
    //   vwmaccu  : vd = +(unsigned(op1) * unsigned(vs2)) + vd
    //   vwmacc   : vd = +(signed(op1)   * signed(vs2))   + vd
    //   vwmaccsu : vd = +(signed(op1)   * unsigned(vs2)) + vd
    //   vwmaccus : vd = +(unsigned(rs1) * signed(vs2))   + vd     (.vx only)
    // 'sew' is the narrow SEW (8 or 16); the 2*SEW product fits in 32 bits.
    function automatic logic [31:0] vtb_wmacc_elem(input rvv_instr_pkg::vec_instr_e instr,
                                                   input logic [31:0] vd_old,
                                                   input logic [31:0] op1,
                                                   input logic [31:0] vs2,
                                                   input int sew);
        import rvv_instr_pkg::*;
        int          w     = 2 * sew;
        bit          sgn_a = instr inside {VWMACC_VV, VWMACC_VX, VWMACCSU_VV, VWMACCSU_VX};
        bit          sgn_b = instr inside {VWMACC_VV, VWMACC_VX, VWMACCUS_VX};
        logic [31:0] a, b;
        if (!(instr inside {VWMACCU_VV, VWMACCU_VX, VWMACC_VV, VWMACC_VX,
                            VWMACCSU_VV, VWMACCSU_VX, VWMACCUS_VX}))
            $fatal(1, "vtb_wmacc_elem: instruction %s not supported", instr.name());
        a = sgn_a ? 32'(vtb_sext(op1, sew)) : vtb_trunc(op1, sew);
        b = sgn_b ? 32'(vtb_sext(vs2, sew)) : vtb_trunc(vs2, sew);
        return vtb_trunc((a * b) + vtb_trunc(vd_old, w), w);
    endfunction
 
    // Value written to the scalar register by vmv.x.s: element 0 of vs2, sign-extended
    // to XLEN=32 when SEW < XLEN (truncated if SEW > XLEN)
    function automatic logic [31:0] vtb_x_from_elem(input logic [31:0] elem, input int sew);
        logic signed [31:0] e;
        if (sew >= 32) return elem[31:0];
        e = 32'(vtb_trunc(elem, sew)) << (32 - sew);   // sign bit of the element -> bit 31
        return e >>> (32 - sew);                       // arithmetic shift back: sign extension
    endfunction

    // ---------------------------------------------------------------------------
    // Instruction encoders
    // ---------------------------------------------------------------------------

    ///////////////////
    // CONFIGURATION //
    ///////////////////

    function automatic logic [10:0] vtb_vtype(input int sew, input int lmul_log2,
                                                input bit vta, input bit vma);
        logic [10:0] v;
        v        = '0;
        v[2:0]   = vtb_lmul_enc(lmul_log2);
        v[5:3]   = vtb_sew_enc(sew);
        v[6]     = vta;
        v[7]     = vma;
        return v;
    endfunction

    // vsetvli rd, rs1, vtype      (AVL taken from register rs1)
    function automatic logic [31:0] vtb_vsetvli(input logic [4:0] rd, input logic [4:0] rs1,
                                                input logic [10:0] vtype);
        return {1'b0, vtype, rs1, 3'b111, rd, OPCODE_OP_V};
    endfunction

    // vsetivli rd, uimm, vtype    (AVL is a 5-bit immediate)
    function automatic logic [31:0] vtb_vsetivli(input logic [4:0] rd, input logic [4:0] uimm,
                                                input logic [10:0] vtype);
        return {2'b11, vtype[9:0], uimm, 3'b111, rd, OPCODE_OP_V};
    endfunction

    ////////////////
    // LOAD/STORE //
    ////////////////

    // Generic vector load/store encoder
    //   [31:29] nf  [28] mew  [27:26] mop  [25] vm  [24:20] lumop/sumop/rs2/vs2
    //   [19:15] rs1 [14:12] width  [11:7] vd/vs3  [6:0] opcode
    function automatic logic [31:0] vtb_vmem(
        input logic [2:0] nf,
        input logic       mew,
        input logic [1:0] mop,
        input logic       vm,           // 1 = unmasked
        input logic [4:0] f_24_20,
        input logic [4:0] rs1,
        input int         eew,
        input logic [4:0] vd_vs3,
        input logic [6:0] opcode
    );
        return {nf, mew, mop, vm, f_24_20, rs1, vtb_width_enc(eew), vd_vs3, opcode};
    endfunction

    // Unit-stride
    function automatic logic [31:0] vtb_vle(input int eew, input logic [4:0] vd,
                                            input logic [4:0] rs1, input logic vm = 1'b1);
        return vtb_vmem(3'd0, 1'b0, MOP_UNIT, vm, 5'b00000, rs1, eew, vd, OPCODE_LOAD);
    endfunction

    function automatic logic [31:0] vtb_vse(input int eew, input logic [4:0] vs3,
                                            input logic [4:0] rs1, input logic vm = 1'b1);
        return vtb_vmem(3'd0, 1'b0, MOP_UNIT, vm, 5'b00000, rs1, eew, vs3, OPCODE_STORE);
    endfunction

    // Strided (stride in scalar register rs2)
    function automatic logic [31:0] vtb_vlse(input int eew, input logic [4:0] vd,
                                            input logic [4:0] rs1, input logic [4:0] rs2,
                                            input logic vm = 1'b1);
        return vtb_vmem(3'd0, 1'b0, MOP_STRIDED, vm, rs2, rs1, eew, vd, OPCODE_LOAD);
    endfunction

    function automatic logic [31:0] vtb_vsse(input int eew, input logic [4:0] vs3,
                                            input logic [4:0] rs1, input logic [4:0] rs2,
                                            input logic vm = 1'b1);
        return vtb_vmem(3'd0, 1'b0, MOP_STRIDED, vm, rs2, rs1, eew, vs3, OPCODE_STORE);
    endfunction

    // Indexed (eew = INDEX element width; index vector in vs2)
    function automatic logic [31:0] vtb_vlxei(input bit ordered, input int eew,
                                                input logic [4:0] vd, input logic [4:0] rs1,
                                                input logic [4:0] vs2, input logic vm = 1'b1);
        return vtb_vmem(3'd0, 1'b0, ordered ? MOP_IDX_ORD : MOP_IDX_UNORD,
                        vm, vs2, rs1, eew, vd, OPCODE_LOAD);
    endfunction

    function automatic logic [31:0] vtb_vsxei(input bit ordered, input int eew,
                                                input logic [4:0] vs3, input logic [4:0] rs1,
                                                input logic [4:0] vs2, input logic vm = 1'b1);
        return vtb_vmem(3'd0, 1'b0, ordered ? MOP_IDX_ORD : MOP_IDX_UNORD,
                        vm, vs2, rs1, eew, vs3, OPCODE_STORE);
    endfunction

    ////////////////
    // ARITHMETIC //
    ////////////////
 
    // Generic OP-V encoder
    //   [31:26] funct6 [25] vm [24:20] vs2 [19:15] vs1/rs1/simm5 [14:12] funct3
    //   [11:7] vd/rd   [6:0] opcode
    function automatic logic [31:0] vtb_opv(
        input logic [5:0] funct6,
        input logic       vm,           // 1 = unmasked
        input logic [4:0] vs2,
        input logic [4:0] op1,          // vs1 / rs1 / simm5 depending on funct3
        input vec_funct3_e funct3,
        input logic [4:0] vd
    );
        return {funct6, vm, vs2, op1, funct3, vd, OPCODE_OP_V};
    endfunction
 
    // vmv.v.v vd, vs1  /  vmv.v.x vd, rs1  /  vmv.v.i vd, simm5
    // (vmerge encoding with vm=1 and vs2=v0 field = 0)
    function automatic logic [31:0] vtb_vmv_vv(input logic [4:0] vd, input logic [4:0] vs1);
        return vtb_opv(F6_VMERGE, 1'b1, 5'd0, vs1, FMT_OPIVV, vd);
    endfunction
 
    function automatic logic [31:0] vtb_vmv_vx(input logic [4:0] vd, input logic [4:0] rs1);
        return vtb_opv(F6_VMERGE, 1'b1, 5'd0, rs1, FMT_OPIVX, vd);
    endfunction
 
    function automatic logic [31:0] vtb_vmv_vi(input logic [4:0] vd, input logic [4:0] simm5);
        return vtb_opv(F6_VMERGE, 1'b1, 5'd0, simm5, FMT_OPIVI_CSRRC, vd);
    endfunction
 
    // vmv<nr>r.v vd, vs2  (OPIVI, funct6=100111, simm5 = nr-1, vm=1)
    // 'nr' is passed as is (1/2/4/8 are legal; any other value makes a reserved
    // encoding, useful for negative tests). 'vm' = 0 is also reserved.
    function automatic logic [31:0] vtb_vmv_nr_r(input int nr, input logic [4:0] vd,
                                                 input logic [4:0] vs2, input logic vm = 1'b1);
        return vtb_opv(F6_VSMUL, vm, vs2, 5'(nr - 1), FMT_OPIVI_CSRRC, vd);
    endfunction

    // Encoder driven by the instruction enum (rvv_instr_pkg::vec_instr_e), for the
    // OPI* integer subset. 'op1' is vs1, rs1 or simm5 according to the _VV/_VX/_VI suffix.
    // vmv.* ignore vs2/vm (forced to 0/1); vmerge.* ignore vm (forced to 0).
    function automatic logic [31:0] vtb_enc_opi(
        input rvv_instr_pkg::vec_instr_e instr,
        input logic [4:0] vd,
        input logic [4:0] vs2,
        input logic [4:0] op1,
        input logic       vm = 1'b1
    );
        import rvv_instr_pkg::*;
        logic [5:0] f6;
        vec_funct3_e f3;
        logic [4:0] s2;
        logic       m;
 
        s2 = vs2;
        m  = vm;
 
        case (instr)
            VADD_VV,   VADD_VX,   VADD_VI:                 f6 = F6_VADD;
            VSUB_VV,   VSUB_VX:                            f6 = F6_VSUB;
            VRSUB_VX,  VRSUB_VI:                           f6 = F6_VRSUB;
            VMINU_VV,  VMINU_VX:                           f6 = F6_VMINU;
            VMIN_VV,   VMIN_VX:                            f6 = F6_VMIN;
            VMAXU_VV,  VMAXU_VX:                           f6 = F6_VMAXU;
            VMAX_VV,   VMAX_VX:                            f6 = F6_VMAX;
            VAND_VV,   VAND_VX,   VAND_VI:                 f6 = F6_VAND;
            VOR_VV,    VOR_VX,    VOR_VI:                  f6 = F6_VOR;
            VXOR_VV,   VXOR_VX,   VXOR_VI:                 f6 = F6_VXOR;
            VSLL_VV,   VSLL_VX,   VSLL_VI:                 f6 = F6_VSLL;
            VSRL_VV,   VSRL_VX,   VSRL_VI:                 f6 = F6_VSRL;
            VSRA_VV,   VSRA_VX,   VSRA_VI:                 f6 = F6_VSRA;
            VMV_VV,    VMV_VX,    VMV_VI: begin f6 = F6_VMERGE; s2 = 5'd0; m = 1'b1; end
            VMERGE_VVM, VMERGE_VXM, VMERGE_VIM: begin f6 = F6_VMERGE; m = 1'b0; end
            default: $fatal(1, "vtb_enc_opi: instruction %s not supported", instr.name());
        endcase
 
        case (instr)
            VADD_VV, VSUB_VV, VMINU_VV, VMIN_VV, VMAXU_VV, VMAX_VV, VAND_VV, VOR_VV,
            VXOR_VV, VSLL_VV, VSRL_VV, VSRA_VV, VMV_VV, VMERGE_VVM:
                f3 = FMT_OPIVV;
            VADD_VX, VSUB_VX, VRSUB_VX, VMINU_VX, VMIN_VX, VMAXU_VX, VMAX_VX, VAND_VX,
            VOR_VX, VXOR_VX, VSLL_VX, VSRL_VX, VSRA_VX, VMV_VX, VMERGE_VXM:
                f3 = FMT_OPIVX;
            default: // the remaining supported ones are the _VI forms
                f3 = FMT_OPIVI_CSRRC;
        endcase
 
        return vtb_opv(f6, m, s2, op1, f3, vd);
    endfunction
 
    // vred<op>.vs vd, vs2, vs1   (OPMVV)  : vd[0] = vs1[0] OP vs2[0..vl-1]
    // vwredsum[u].vs vd, vs2, vs1 (OPIVV) : vd[0] (2*SEW) = vs1[0] (2*SEW) + ext(vs2[0..vl-1])
    function automatic logic [31:0] vtb_enc_red(
        input rvv_instr_pkg::vec_instr_e instr,
        input logic [4:0] vd,
        input logic [4:0] vs2,
        input logic [4:0] vs1,
        input logic       vm = 1'b1
    );
        logic [5:0] f6;
        case (instr)
            rvv_instr_pkg::VWREDSUMU_VS: return vtb_opv(F6_VWREDSUMU, vm, vs2, vs1, FMT_OPIVV, vd);
            rvv_instr_pkg::VWREDSUM_VS:  return vtb_opv(F6_VWREDSUM,  vm, vs2, vs1, FMT_OPIVV, vd);
            default: ;
        endcase
        case (instr)
            rvv_instr_pkg::VREDSUM_VS:  f6 = F6_VREDSUM;
            rvv_instr_pkg::VREDAND_VS:  f6 = F6_VREDAND;
            rvv_instr_pkg::VREDOR_VS:   f6 = F6_VREDOR;
            rvv_instr_pkg::VREDXOR_VS:  f6 = F6_VREDXOR;
            rvv_instr_pkg::VREDMINU_VS: f6 = F6_VREDMINU;
            rvv_instr_pkg::VREDMIN_VS:  f6 = F6_VREDMIN;
            rvv_instr_pkg::VREDMAXU_VS: f6 = F6_VREDMAXU;
            rvv_instr_pkg::VREDMAX_VS:  f6 = F6_VREDMAX;
            default: $fatal(1, "vtb_enc_red: instruction %s not supported", instr.name());
        endcase
        return vtb_opv(f6, vm, vs2, vs1, FMT_OPMVV_CSRRS, vd);
    endfunction

    // vmacc / vnmsac / vmadd / vnmsub  .vv (OPMVV) and .vx (OPMVX)
    //   assembly: vmacc.vv vd, vs1, vs2  /  vmacc.vx vd, rs1, vs2
    //   'op1' is vs1 or rs1 according to the _VV/_VX suffix
    function automatic logic [31:0] vtb_enc_mac(
        input rvv_instr_pkg::vec_instr_e instr,
        input logic [4:0] vd,
        input logic [4:0] vs2,
        input logic [4:0] op1,
        input logic       vm = 1'b1
    );
        logic [5:0]  f6;
        vec_funct3_e f3;
        case (instr)
            rvv_instr_pkg::VMACC_VV:  begin f6 = F6_VMACC;  f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VMACC_VX:  begin f6 = F6_VMACC;  f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VNMSAC_VV: begin f6 = F6_VNMSAC; f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VNMSAC_VX: begin f6 = F6_VNMSAC; f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VMADD_VV:  begin f6 = F6_VMADD;  f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VMADD_VX:  begin f6 = F6_VMADD;  f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VNMSUB_VV: begin f6 = F6_VNMSUB; f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VNMSUB_VX: begin f6 = F6_VNMSUB; f3 = FMT_OPMVX_CSRRSI; end
            default: $fatal(1, "vtb_enc_mac: instruction %s not supported", instr.name());
        endcase
        return vtb_opv(f6, vm, vs2, op1, f3, vd);
    endfunction

    // vmul / vmulh / vmulhu / vmulhsu  .vv (OPMVV) and .vx (OPMVX)
    //   assembly: vmul.vv vd, vs2, vs1  /  vmul.vx vd, vs2, rs1
    //   'op1' is vs1 or rs1 according to the _VV/_VX suffix
    function automatic logic [31:0] vtb_enc_mul(
        input rvv_instr_pkg::vec_instr_e instr,
        input logic [4:0] vd,
        input logic [4:0] vs2,
        input logic [4:0] op1,
        input logic       vm = 1'b1
    );
        logic [5:0]  f6;
        vec_funct3_e f3;
        case (instr)
            rvv_instr_pkg::VMUL_VV:    begin f6 = F6_VMUL;    f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VMUL_VX:    begin f6 = F6_VMUL;    f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VMULH_VV:   begin f6 = F6_VMULH;   f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VMULH_VX:   begin f6 = F6_VMULH;   f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VMULHU_VV:  begin f6 = F6_VMULHU;  f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VMULHU_VX:  begin f6 = F6_VMULHU;  f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VMULHSU_VV: begin f6 = F6_VMULHSU; f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VMULHSU_VX: begin f6 = F6_VMULHSU; f3 = FMT_OPMVX_CSRRSI; end
            default: $fatal(1, "vtb_enc_mul: instruction %s not supported", instr.name());
        endcase
        return vtb_opv(f6, vm, vs2, op1, f3, vd);
    endfunction

    // vwadd[u] / vwsub[u]  .vv/.wv (OPMVV) and .vx/.wx (OPMVX)
    //   assembly: vwadd.wv vd, vs2, vs1  /  vwadd.wx vd, vs2, rs1
    //   'op1' is vs1 or rs1 according to the _V*/_X suffix
    function automatic logic [31:0] vtb_enc_wadd(
        input rvv_instr_pkg::vec_instr_e instr,
        input logic [4:0] vd,
        input logic [4:0] vs2,
        input logic [4:0] op1,
        input logic       vm = 1'b1
    );
        logic [5:0]  f6;
        vec_funct3_e f3;
        case (instr)
            rvv_instr_pkg::VWADDU_VV: begin f6 = F6_VWADDU;   f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWADDU_VX: begin f6 = F6_VWADDU;   f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWADD_VV:  begin f6 = F6_VWADD;    f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWADD_VX:  begin f6 = F6_VWADD;    f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWSUBU_VV: begin f6 = F6_VWSUBU;   f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWSUBU_VX: begin f6 = F6_VWSUBU;   f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWSUB_VV:  begin f6 = F6_VWSUB;    f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWSUB_VX:  begin f6 = F6_VWSUB;    f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWADDU_WV: begin f6 = F6_VWADDU_W; f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWADDU_WX: begin f6 = F6_VWADDU_W; f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWADD_WV:  begin f6 = F6_VWADD_W;  f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWADD_WX:  begin f6 = F6_VWADD_W;  f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWSUBU_WV: begin f6 = F6_VWSUBU_W; f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWSUBU_WX: begin f6 = F6_VWSUBU_W; f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWSUB_WV:  begin f6 = F6_VWSUB_W;  f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWSUB_WX:  begin f6 = F6_VWSUB_W;  f3 = FMT_OPMVX_CSRRSI; end
            default: $fatal(1, "vtb_enc_wadd: instruction %s not supported", instr.name());
        endcase
        return vtb_opv(f6, vm, vs2, op1, f3, vd);
    endfunction

    // vwmulu / vwmul / vwmulsu  .vv (OPMVV) and .vx (OPMVX)
    //   assembly: vwmul.vv vd, vs2, vs1  /  vwmul.vx vd, vs2, rs1
    //   'op1' is vs1 or rs1 according to the _VV/_VX suffix
    function automatic logic [31:0] vtb_enc_wmul(
        input rvv_instr_pkg::vec_instr_e instr,
        input logic [4:0] vd,
        input logic [4:0] vs2,
        input logic [4:0] op1,
        input logic       vm = 1'b1
    );
        logic [5:0]  f6;
        vec_funct3_e f3;
        case (instr)
            rvv_instr_pkg::VWMULU_VV:  begin f6 = F6_VWMULU;  f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWMULU_VX:  begin f6 = F6_VWMULU;  f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWMUL_VV:   begin f6 = F6_VWMUL;   f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWMUL_VX:   begin f6 = F6_VWMUL;   f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWMULSU_VV: begin f6 = F6_VWMULSU; f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWMULSU_VX: begin f6 = F6_VWMULSU; f3 = FMT_OPMVX_CSRRSI; end
            default: $fatal(1, "vtb_enc_wmul: instruction %s not supported", instr.name());
        endcase
        return vtb_opv(f6, vm, vs2, op1, f3, vd);
    endfunction

    // vwmaccu / vwmacc / vwmaccsu  .vv (OPMVV) and .vx (OPMVX), vwmaccus .vx only
    //   assembly: vwmacc.vv vd, vs1, vs2  /  vwmacc.vx vd, rs1, vs2
    //   'op1' is vs1 or rs1 according to the _VV/_VX suffix
    function automatic logic [31:0] vtb_enc_wmacc(
        input rvv_instr_pkg::vec_instr_e instr,
        input logic [4:0] vd,
        input logic [4:0] vs2,
        input logic [4:0] op1,
        input logic       vm = 1'b1
    );
        logic [5:0]  f6;
        vec_funct3_e f3;
        case (instr)
            rvv_instr_pkg::VWMACCU_VV:  begin f6 = F6_VWMACCU;  f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWMACCU_VX:  begin f6 = F6_VWMACCU;  f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWMACC_VV:   begin f6 = F6_VWMACC;   f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWMACC_VX:   begin f6 = F6_VWMACC;   f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWMACCSU_VV: begin f6 = F6_VWMACCSU; f3 = FMT_OPMVV_CSRRS;  end
            rvv_instr_pkg::VWMACCSU_VX: begin f6 = F6_VWMACCSU; f3 = FMT_OPMVX_CSRRSI; end
            rvv_instr_pkg::VWMACCUS_VX: begin f6 = F6_VWMACCUS; f3 = FMT_OPMVX_CSRRSI; end
            default: $fatal(1, "vtb_enc_wmacc: instruction %s not supported", instr.name());
        endcase
        return vtb_opv(f6, vm, vs2, op1, f3, vd);
    endfunction

    // vmv.x.s rd, vs2   (OPMVV, funct6=VWXUNARY0, vs1=0)  : x[rd] = sext(vs2[0])
    function automatic logic [31:0] vtb_vmv_xs(input logic [4:0] rd, input logic [4:0] vs2);
        return vtb_opv(F6_VWXUNARY0, 1'b1, vs2, 5'b00000, FMT_OPMVV_CSRRS, rd);
    endfunction
 
    // vmv.s.x vd, rs1   (OPMVX, funct6=VRXUNARY0, vs2=0)  : vd[0] = x[rs1]
    function automatic logic [31:0] vtb_vmv_sx(input logic [4:0] vd, input logic [4:0] rs1);
        return vtb_opv(F6_VRXUNARY0, 1'b1, 5'd0, rs1, FMT_OPMVX_CSRRSI, vd);
    endfunction
 
    // Enum-driven version: 'dst' is rd (VMV_XS) or vd (VMV_SX), 'src' is vs2 or rs1
    function automatic logic [31:0] vtb_enc_scalar_move(
        input rvv_instr_pkg::vec_instr_e instr,
        input logic [4:0] dst,
        input logic [4:0] src
    );
        case (instr)
            rvv_instr_pkg::VMV_XS: return vtb_vmv_xs(dst, src);
            rvv_instr_pkg::VMV_SX: return vtb_vmv_sx(dst, src);
            default: $fatal(1, "vtb_enc_scalar_move: instruction %s not supported", instr.name());
        endcase
    endfunction

    // ---------------------------------------------------------------------------
    // Mask unary ops (OPMVV, the operation is selected by the vs1 field)
    // ---------------------------------------------------------------------------

    // VWXUNARY0 vs1 codes
    localparam logic [4:0] VS1_VCPOP  = 5'b10000;
    localparam logic [4:0] VS1_VFIRST = 5'b10001;
    // VMUNARY0 vs1 codes
    localparam logic [4:0] VS1_VMSBF  = 5'b00001;
    localparam logic [4:0] VS1_VMSOF  = 5'b00010;
    localparam logic [4:0] VS1_VMSIF  = 5'b00011;
    localparam logic [4:0] VS1_VIOTA  = 5'b10000;
    localparam logic [4:0] VS1_VID    = 5'b10001;

    // vcpop.m rd, vs2 / vfirst.m rd, vs2           : 'dst' is rd
    // vmsbf.m / vmsif.m / vmsof.m / viota.m vd, vs2 : 'dst' is vd
    // vid.v vd                                      : vs2 must be 0 (nonzero is reserved)
    function automatic logic [31:0] vtb_enc_munary(
        input rvv_instr_pkg::vec_instr_e instr,
        input logic [4:0] dst,
        input logic [4:0] vs2,
        input logic       vm = 1'b1
    );
        case (instr)
            rvv_instr_pkg::VCPOP_M:  return vtb_opv(F6_VWXUNARY0, vm, vs2, VS1_VCPOP,  FMT_OPMVV_CSRRS, dst);
            rvv_instr_pkg::VFIRST_M: return vtb_opv(F6_VWXUNARY0, vm, vs2, VS1_VFIRST, FMT_OPMVV_CSRRS, dst);
            rvv_instr_pkg::VMSBF_M:  return vtb_opv(F6_VMUNARY0,  vm, vs2, VS1_VMSBF,  FMT_OPMVV_CSRRS, dst);
            rvv_instr_pkg::VMSOF_M:  return vtb_opv(F6_VMUNARY0,  vm, vs2, VS1_VMSOF,  FMT_OPMVV_CSRRS, dst);
            rvv_instr_pkg::VMSIF_M:  return vtb_opv(F6_VMUNARY0,  vm, vs2, VS1_VMSIF,  FMT_OPMVV_CSRRS, dst);
            rvv_instr_pkg::VIOTA_M:  return vtb_opv(F6_VMUNARY0,  vm, vs2, VS1_VIOTA,  FMT_OPMVV_CSRRS, dst);
            rvv_instr_pkg::VID_V:    return vtb_opv(F6_VMUNARY0,  vm, vs2, VS1_VID,    FMT_OPMVV_CSRRS, dst);
            default: $fatal(1, "vtb_enc_munary: instruction %s not supported", instr.name());
        endcase
    endfunction

    // Mask golden models. A mask register holds element i in bit i, whatever SEW/LMUL is.
    // 'v0' is the mask operand, ignored when vm = 1; only elements below vl take part.
    function automatic bit vtb_mask_active(input logic [VPU_VLEN-1:0] v0, input bit vm,
                                           input int i);
        return vm || v0[i];
    endfunction

    // vcpop.m: number of active set bits below vl
    function automatic logic [31:0] vtb_mask_cpop(input logic [VPU_VLEN-1:0] src,
                                                  input logic [VPU_VLEN-1:0] v0,
                                                  input bit vm, input int vl);
        logic [31:0] n = '0;
        for (int i = 0; i < vl; i++)
            if (vtb_mask_active(v0, vm, i) && src[i]) n++;
        return n;
    endfunction

    // vfirst.m: index of the lowest active set bit below vl, -1 if none
    function automatic logic [31:0] vtb_mask_first(input logic [VPU_VLEN-1:0] src,
                                                   input logic [VPU_VLEN-1:0] v0,
                                                   input bit vm, input int vl);
        for (int i = 0; i < vl; i++)
            if (vtb_mask_active(v0, vm, i) && src[i]) return 32'(i);
        return 32'hFFFF_FFFF;
    endfunction

    // viota.m element 'idx' (active): active set bits strictly below idx, truncated to SEW
    function automatic logic [31:0] vtb_iota_elem(input logic [VPU_VLEN-1:0] src,
                                                  input logic [VPU_VLEN-1:0] v0,
                                                  input bit vm, input int idx, input int sew);
        return vtb_trunc(vtb_mask_cpop(src, v0, vm, idx), sew);
    endfunction

endpackage