`timescale 1ns/1ps
`include "Editor_Defs.vh"
// keyboard, editor, parser and typing screen
// graph keys go to the graph
module Keyboard_Board (
    input clk,
    input graph_view,
    input mouse_on,
    input btnC, btnU, btnD, btnL, btnR,
    input PS2Clk, PS2Data,
    input frame_begin,
    input [12:0] pixel_index,
    output [15:0] colour,
    output key_valid,
    output [7:0] key_code,
    output key_eaten,
    output [3:0] arrows,
    output pw_we,
    output [9:0] pw_addr,
    output [39:0] pw_data,
    output parse_done,
    output [3:0] done_slot,
    output parse_bad,
    output parse_blank,
    output [15:0] led
);
    // power-up reset, about 1.3 ms
    reg [15:0] startup = 0;

    always @ (posedge clk) if (startup != 16'hFFFF) startup <= startup + 1;
    wire reset = startup != 16'hFFFF;
    reg [2:0] fs = 0;

    always @ (posedge clk) fs <= {fs[1:0], frame_begin};
    wire frame_tick = fs[1] && !fs[2];      // one pulse per OLED frame
    wire keyboard_fault;
    wire [7:0] last_scan;
    // keyboard stops listening in mouse mode
    Keyboard_Input keyboard (clk, reset || mouse_on, PS2Clk, PS2Data, key_valid, key_code, last_scan,
        arrows, keyboard_fault);
    // debounce 20 samples at 1 ms
    (* ASYNC_REG="TRUE" *) reg [4:0] b1 = 0, b2 = 0;
    reg [4:0] stable = 0, press = 0;
    reg [4:0] debounce[0:4];
    reg [15:0] ms_count = 0;
    integer k;

    always @ (posedge clk) begin
        b1 <= {btnC, btnU, btnD, btnL, btnR};
        b2 <= b1;
        press <= 0;
        if (reset) begin
            ms_count <= 0;
            stable <= 0;
            for (k = 0; k < 5; k = k + 1) debounce[k] <= 0;
        end
        else if (ms_count == 49999) begin
            ms_count <= 0;
            for (k = 0; k < 5; k = k + 1) begin
                if (b2[k] == stable[k]) debounce[k] <= 0;
                else if (debounce[k] == 19) begin
                    stable[k] <= b2[k];
                    press[k] <= b2[k];
                    debounce[k] <= 0;
                end
                else debounce[k] <= debounce[k] + 1;
            end
        end
        else ms_count <= ms_count + 1;
    end
    // buttons move around the toolbar
    reg [1:0] page = 0, choice = 0;
    reg toolbar_changed = 0;

    `include "Tool_Table.vh"

    always @ (posedge clk) begin
        toolbar_changed <= 0;
        if (reset) begin
            page <= 0;
            choice <= 0;
        end
        else begin
            if (press[0]) begin
                choice <= choice == 2 ? 0 : choice + 1;
                toolbar_changed <= 1;
            end
            if (press[1]) begin
                choice <= choice == 0 ? 2 : choice - 1;
                toolbar_changed <= 1;
            end
            if (press[2] || (key_valid && key_code == 8'hC0)) begin
                page <= page + 1;
                toolbar_changed <= 1;
            end
            if (press[3]) begin
                page <= page - 1;
                toolbar_changed <= 1;
            end
        end
    end
    // FIFO holds keys during a repaint
    reg [7:0] fifo[0:15];
    reg [3:0] wp = 0, rp = 0;
    reg [4:0] count = 0;
    reg overflow = 0;
    wire editor_ready, display_busy, changed;
    wire parse_no_draw;
    // keys the graph keeps for itself
    wire graph_key = key_code == `LEFT || key_code == `RIGHT || key_code == `UP || key_code == `DOWN ||
        key_code == "+" || key_code == "=" || key_code == "-" || key_code == `ENTER;
    assign key_eaten = key_code == `ESC || (graph_view && graph_key);
    // a key or the centre button goes in
    wire push = (key_valid && key_code != 8'hC0 && !key_eaten) || press[4];
    wire pop = count != 0 && editor_ready && !changed && !toolbar_changed;
    wire take_push = push && (count < 16 || pop);

    always @ (posedge clk) begin
        if (reset) begin
            wp <= 0;
            rp <= 0;
            count <= 0;
            overflow <= 0;
        end
        else begin
            if (take_push) begin
                fifo[wp] <= key_valid ? key_code : tool(page, choice);
                wp <= wp + 1;
            end
            else if (push) overflow <= 1;
            if (pop) rp <= rp + 1;
            case ({take_push, pop})
                2'b10: count <= count + 1;
                2'b01: count <= count - 1;
                default: ;
            endcase
        end
    end
    wire [2:0] slot;
    wire [6:0] length, cursor;
    wire [3:0] status;
    wire [5:0] read_index, export_length;
    wire [7:0] read_token, export_token;
    wire [4:0] export_index;
    wire submit, accepted;
    Equation_Editor editor (.clk(clk), .reset(reset), .event_valid(pop), .event_code(fifo[rp]),
        .display_busy(display_busy), .parse_done(parse_done), .parse_no_draw(parse_no_draw), .parse_bad(parse_bad),
            .ready(editor_ready), .changed(changed), .slot(slot), .length(length), .cursor(cursor),
                .status(status), .read_index(read_index), .read_token(read_token), .submit(submit),
                    .export_length(export_length), .export_index(export_index),
                        .export_token(export_token), .accepted(accepted));
    // snapshot stays fixed while parsing
    // a good formula goes straight to the engine
    Parser parser (.clk(clk), .start(submit), .slot({1'b0, slot}), .hold(1'b0), .busy(), .t_slot(),
        .t_idx(export_index), .t_tok(export_token), .t_len(export_length), .pw_we(pw_we),
            .pw_addr(pw_addr), .pw_data(pw_data), .done(parse_done), .done_slot(done_slot),
                .bad(parse_bad), .blank(parse_blank), .no_draw(parse_no_draw), .bad_pos());
    reg view_d = 0, mouse_d = 0;

    always @ (posedge clk) begin
        view_d <= graph_view;
        mouse_d <= mouse_on;
    end
    Equation_Display screen (.clk(clk), .reset(reset), .refresh(changed || toolbar_changed ||
        graph_view != view_d || mouse_on != mouse_d), .frame_tick(frame_tick), .length(length),
            .cursor(cursor), .slot(slot), .status(mouse_on ? 4'd8 : graph_view &&
                status < 2 ? 4'd7 : status), .page(page), .choice(choice), .read_index(read_index),
                    .read_token(read_token), .pixel_index(pixel_index), .pixel_colour(colour),
                        .busy(display_busy));
    assign led = {overflow, keyboard_fault, display_busy, accepted, 1'b0, slot, last_scan};
endmodule
