// Copyright 2026 CEIMM-UPM
// Solderpad Hardware License, Version 2.1, see LICENSE.md for details.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// Based on if_xif_exe.sv from the INTERA-GROUP/xif_wrapper project
// (licensed under the Apache License 2.0).
// Modifications by Ane Corral (ane.corral@upm.es).

import cvxif_types_pkg::x_issue_fifo_res_t;
import vpu_pkg::*;

interface if_xif_exe;

    // instruction issue signal
    logic                wrapper_exe_instr_valid;      // instruction valid
    vpu_compl_issue_t    wrapper_exe_instr_issue;
    logic                exe_wrapper_recv_instr_ready; // exe block is ready to receive new instruction
  
    logic                wrapper_exe_recv_result_ready;// ready to receive result
    vpu_issue_fifo_res_t exe_wrapper_result;

    // Operand collection (dispatcher <-> register file).
    // The next fragment is presented to the register file before it is issued, so its
    // operands can be read over several cycles. The FU payload above keeps the last
    // issued fragment until the issue fires (results in flight still refer to it).
    logic                wrapper_rf_req;               // fragment presented, hazards cleared
    vpu_compl_issue_t    wrapper_rf_issue;             // the presented fragment
    logic                rf_wrapper_opnd_ready;        // all its operands available this cycle

    // Write-back (register file -> dispatcher).
    // Each bank has one write port, so a result can wait in the register file's
    // write buffer before it reaches the bank.
    logic                rf_wrapper_wr_ready;          // FU write buffer free: the FU may issue
    logic                rf_wrapper_wb_valid;          // a result is in the VRF (or needs no write)
    dispatch_sideband_t  rf_wrapper_wb_frag;           // fragment of that result

    modport exe_unit (    // Execution unit point of view
        input  wrapper_exe_instr_valid,
        input  wrapper_exe_instr_issue,
        output exe_wrapper_recv_instr_ready,
        input  wrapper_exe_recv_result_ready,
        output exe_wrapper_result
    );

    modport xif_wrapper (   // Wrapper point of view
        output wrapper_exe_instr_valid,
        output wrapper_exe_instr_issue,
        input  exe_wrapper_recv_instr_ready,
        output wrapper_exe_recv_result_ready,
        input  exe_wrapper_result,
        output wrapper_rf_req,
        output wrapper_rf_issue,
        input  rf_wrapper_opnd_ready,
        input  rf_wrapper_wr_ready,
        input  rf_wrapper_wb_valid,
        input  rf_wrapper_wb_frag
    );

    modport register_file (     // Monitor ongoing instructions
        input  wrapper_exe_instr_valid,
        input  wrapper_exe_instr_issue,
        input  wrapper_exe_recv_result_ready,
        input  exe_wrapper_result,
        input  wrapper_rf_req,
        input  wrapper_rf_issue,
        output rf_wrapper_opnd_ready,
        output rf_wrapper_wr_ready,
        output rf_wrapper_wb_valid,
        output rf_wrapper_wb_frag
    );

endinterface //if_xif_exe