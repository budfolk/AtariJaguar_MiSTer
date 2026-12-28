// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// AtariJaguar: Anschluss des Jaguars an den MiSTer-Rahmen (sys, unveraendert).
module emu
(
	`include "sys/emu_ports.vh"
);

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign DDRAM_CLK = clk;
assign DDRAM_BURSTCNT = 8'd1;
wire [18:0] mra;
assign DDRAM_ADDR = 29'h0600_0000 | {10'd0, mra};  // Phrasen: Byte $30000000 bis $303FFFFF, frei fuer Kerne; darunter arbeitet Linux (melder.v)
assign VGA_SL = 0;
assign VGA_F1 = 0;
assign VGA_SCALER = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;
assign AUDIO_MIX = 0;
assign LED_DISK = 0;
assign LED_POWER = 0;
assign BUTTONS = 0;

`include "build_id.v"
localparam CONF_STR = {
	"AtariJaguar;;",
	"-;",
	"FS1,J64JAGROMBIN,Load Cartridge;",
	"-;",
	"O[122:121],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
	"-;",
	"S1,AJC,Insert CD;",
	"O[2],Region,NTSC (60Hz),PAL (50Hz);",
	"O[1],Speed Display,Off,On;",
	"-;",
	"R[0],Reset and close OSD;",
	"J1,A,B,C,Option,Pause,1,2,3,4,5,6,7,8,9,0,Star,Hash;",
	"jn,A,B,Y,Select,Start;",
	"jp,A,B,Y,Select,Start;",
	"V,v",`BUILD_DATE
};

wire clk, clk4, clks, locked;
pll pll(.refclk(CLK_50M), .clk(clk), .clk4(clk4), .clks(clks), .locked(locked));
reg [2:0] an = 0;
always @(posedge clk or negedge locked) if (~locked) an <= 0; else an <= {an[1:0], 1'b1};
reg [1:0] rs = 0;
always @(posedge clk) rs <= {rs[0], RESET};

wire [127:0] status;
wire  [31:0] joy0, joy1;
wire   [1:0] buttons;
wire         dl, dwr, dwait, halt;
wire  [15:0] di, dd;
wire  [26:0] da;
wire         ro, sbw;
wire   [1:0] ein, srd, swr, sack;            // 0 Spielstand, 1 CD-Abbild
wire  [31:0] slba;
assign swr[1] = 0;
wire  [63:0] gr;
wire  [12:0] sba;
wire  [15:0] sbd, sbq;
hps_io #(.CONF_STR(CONF_STR), .WIDE(1), .VDNUM(2)) hps_io
(
	.clk_sys(clk), .HPS_BUS(HPS_BUS), .EXT_BUS(), .gamma_bus(), .buttons(buttons), .status(status), .status_menumask(16'd0),
	.joystick_0(joy0), .joystick_1(joy1),
	.ioctl_download(dl), .ioctl_index(di), .ioctl_wr(dwr), .ioctl_addr(da), .ioctl_dout(dd), .ioctl_wait(dwait),
	.img_mounted(ein), .img_readonly(ro), .img_size(gr), .sd_lba('{32'd0, slba}), .sd_blk_cnt('{6'd0, 6'd7}), .sd_rd(srd), .sd_wr(swr), .sd_ack(sack),
	.sd_buff_addr(sba), .sd_buff_dout(sbd), .sd_buff_din('{sbq, 16'd0}), .sd_buff_wr(sbw)
);
wire modul = dl & di[5:0] == 6'd1;
wire boot  = dl & di == 16'd0;                // games/AtariJaguar/boot.rom, laedt der MiSTer beim Start des Kerns

wire        ready, tgl, cwe, cref, crom, chit, oe, mute;
wire [23:3] ca;
wire  [7:0] cbe;
wire [63:0] cd, sq;
wire [15:0] dqo, sl, sr;
wire        hb, vb;
kern kern(.clk(clk), .an(an[2]), .reset(rs[1] | status[0] | buttons[1]), .d_on(modul | boot), .d_b(boot), .d_wr((modul | boot) & dwr), .d_a(da), .d_d(dd), .d_wait(dwait), .halt(halt),
	.ready(ready), .c_tgl(tgl), .c_we(cwe), .c_ref(cref), .c_rom(crom), .c_hit(chit), .c_a(ca), .c_be(cbe), .c_d(cd), .s_rdata(sq),
	.ce_all(CE_PIXEL), .hblank(hb), .vblank(vb), .hs(VGA_HS), .vs(VGA_VS), .r(VGA_R), .g(VGA_G), .b(VGA_B),
	.snd_l(sl), .snd_r(sr), .snd_e(), .mute(mute), .joy0(joy0), .joy1(joy1), .pal(status[2]), 
	.s_ein(ein[1]), .s_voll(|gr), .s_ack(sack[1]), .s_bwe(sbw), .s_ba(sba[10:0]), .s_bd(sbd), .s_rd(srd[1]), .s_lba(slba), .anz(status[1]),
	.ein(ein[0]), .ro(ro), .voll(|gr), .ack(sack[0]), .bwe(sbw & sba[12:8] == 5'd0), .ba(sba[7:0]), .bd(sbd), .bq(sbq), .rd(srd[0]), .wr(swr[0]),
	.dbusy(DDRAM_BUSY), .dqv(DDRAM_DOUT_READY), .da(mra), .dbe(DDRAM_BE), .dd(DDRAM_DIN), .dwe(DDRAM_WE), .drd(DDRAM_RD), .dq(DDRAM_DOUT));

assign CLK_VIDEO = clk;
assign VGA_DE = ~(hb | vb);
wire [1:0] ar = status[122:121];
assign VIDEO_ARX = (!ar) ? 13'd4 : (ar - 1'd1);
assign VIDEO_ARY = (!ar) ? 13'd3 : 13'd0;
assign AUDIO_S = 1;
assign AUDIO_L = (mute | halt) ? 16'd0 : sl;
assign AUDIO_R = (mute | halt) ? 16'd0 : sr;
assign LED_USER = modul;

sdram mem(.clk4(clk4), .reset(~an[2]), .c_tgl(tgl), .c_we(cwe), .c_ref(cref), .c_rom(crom), .c_hit(chit), .c_a(ca), .c_be(cbe), .c_d(cd),
	.rdata(sq), .ready(ready), .s_a(SDRAM_A), .s_ba(SDRAM_BA), .s_ras(SDRAM_nRAS), .s_cas(SDRAM_nCAS), .s_we(SDRAM_nWE), .s_dqo(dqo), .s_oe(oe), .s_dqi(SDRAM_DQ));
assign SDRAM_DQ = oe ? dqo : 16'hZZZZ;
assign {SDRAM_DQMH, SDRAM_DQML} = SDRAM_A[12:11];
assign SDRAM_nCS = 0;
assign SDRAM_CKE = 1;
altddio_out #(.extend_oe_disable("OFF"), .intended_device_family("Cyclone V"), .invert_output("OFF"), .lpm_hint("UNUSED"), .lpm_type("altddio_out"),
	.oe_reg("UNREGISTERED"), .power_up_high("OFF"), .width(1))
	sdclk(.datain_h(1'b1), .datain_l(1'b0), .outclock(clks), .dataout(SDRAM_CLK), .aclr(1'b0), .aset(1'b0), .oe(1'b1), .outclocken(1'b1), .sclr(1'b0), .sset(1'b0));

endmodule
