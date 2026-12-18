// Copyright 2026 CEIMM-UPM
// Solderpad Hardware License, Version 2.1, see LICENSE.md for details.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Ane Corral (ane.corral@upm.es)
//
// Vector register file storage, FPGA (Xilinx) implementation. 

module vregfile_fpga #(
    parameter int unsigned NumBanks  = 4,
    parameter int unsigned NumWords  = 32,
    parameter int unsigned DataWidth = 128,
    parameter int unsigned NumRPorts = 3
) (
    input  logic                                                     clk_i,
    input  logic                                                     rst_ni,

    input  logic [NumBanks-1:0][NumRPorts-1:0][$clog2(NumWords)-1:0] raddr_i,
    output logic [NumBanks-1:0][NumRPorts-1:0][DataWidth-1:0]        rdata_o,
    input  logic [NumBanks-1:0][NumRPorts-1:0]                       re_i,

    input  logic [NumBanks-1:0]                                      we_i,
    input  logic [NumBanks-1:0][$clog2(NumWords)-1:0]                waddr_i,
    input  logic [NumBanks-1:0][DataWidth-1:0]                       wdata_i,
    input  logic [NumBanks-1:0][DataWidth-1:0]                       wbe_i     // bit enable
);

    // (* ram_style = "distributed" *)
    logic [NumBanks-1:0][NumWords-1:0][DataWidth-1:0] mem_q;

    always_comb begin : read_ports
        for (int b = 0; b < NumBanks; b++)
            for (int p = 0; p < NumRPorts; p++)
                rdata_o[b][p] = mem_q[b][raddr_i[b][p]];
    end

    always_ff @(posedge clk_i) begin : write_port
        for (int b = 0; b < NumBanks; b++)
            for (int i = 0; i < DataWidth; i++)
                if (we_i[b] && wbe_i[b][i])
                    mem_q[b][waddr_i[b]][i] <= wdata_i[b][i];
    end

    logic unused_rst;
    assign unused_rst = rst_ni;

endmodule
