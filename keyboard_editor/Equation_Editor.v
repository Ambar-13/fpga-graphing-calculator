`timescale 1ns/1ps
`include "Editor_Defs.vh"
// small text editor, 7 saved equations
// an edit rebuilds the line one token per clock
module Equation_Editor (
    input clk, reset,
    input event_valid,
    input [7:0] event_code,
    input display_busy,
    input parse_done, parse_bad, parse_no_draw,
    output ready,
    output reg changed = 0,
    output reg [2:0] slot = 0,
    output reg [6:0] length = 0,
    output reg [6:0] cursor = 0,
    output reg [3:0] status = 0,
    input [5:0] read_index,
    output [7:0] read_token,
    output reg submit = 0,
    output reg [5:0] export_length = 0,
    input [4:0] export_index,
    output reg [7:0] export_token = 0,
    output reg accepted = 0
);
    // status 0 editing, 1 valid, 2 error
    // 3-4 too long, 5 nesting, 6 checking, 9 cannot display

    // token is the line being edited, temporary its next version
    // saved holds 7 equations of 64 entries
    reg [7:0] token[0:63], temporary[0:63], saved[0:447], exported[0:31];
    reg [6:0] saved_len[0:6], saved_cur[0:6];
    // parent is the enclosing group
    // mate is the matching group end, middle the fraction bar
    reg [5:0] parent[0:63], mate[0:63], middle[0:63], stack[0:7];
    reg [3:0] depth = 0, max_depth = 0;
    reg [4:0] state = 1;
    localparam IDLE = 0, REBUILD = 1, FINISH = 2, BUILD = 3, COPY = 4, FIND_BASE = 5, NAV = 6, SAVE = 7,
        LOAD = 8, EXPORT = 9, WAIT_PARSE = 10;
    // i walks the tokens and is reused by each state
    reg [6:0] i = 0, j = 0, begin_at = 0, finish_at = 0, new_length = 0, new_cursor = 0;
    reg [7:0] insert0 = 0, insert1 = 0, insert2 = 0;
    reg [2:0] insert_count = 0, target_slot = 0;
    reg [1:0] edit_kind = 0;  // 0 insert, 1 delete, 2 wrap
    reg [5:0] group = 63;
    reg [7:0] nav_key = 0;
    reg [6:0] export_count = 0;
    reg [1:0] expansion = 0;            // which symbol of a marker goes out next
    reg [7:0] out_token;
    reg [1:0] out_count;
    integer n;
    assign ready = (state == IDLE && !display_busy);
    assign read_token = token[read_index];

    always @ (posedge clk) export_token <= exported[export_index];

    function opening(input [7:0] t);
        opening = (t == "(" || (t >= 8'h80 && t <= 8'h8A) || t == `FRAC || t == `POWER);
    endfunction

    function closing(input [7:0] t);
        closing = (t == ")" || t == `FEND || t == `PEND);
    endfunction

    function digit(input [7:0] t);
        digit = (t >= "0" && t <= "9") || t == ".";
    endfunction

    // what a token becomes for the parser
    always @ (*) begin
        out_count = 1;
        out_token = token[i[5:0]];
        case (token[i[5:0]])
            `FRAC: out_token = "(";
            `BAR: begin
                out_count = 3;
                out_token = expansion == 0 ? ")" : expansion == 1 ? "/" : "(";
            end
            `FEND, `PEND: out_token = ")";
            `POWER: begin
                out_count = 2;
                out_token = expansion == 0 ? "^" : "(";
            end
            default: ;
        endcase
    end
    // signs step past powers and fractions
    wire is_sign = event_code == "+" || event_code == "-" || event_code == "*" || event_code == "=";
    wire finished = cursor != 0 && cursor < length && ((token[cursor] == `PEND &&
        token[cursor - 1] != `POWER) || (token[cursor] == `FEND && token[cursor - 1] != `BAR));
    wire [6:0] put_at = (is_sign && finished) ? cursor + 7'd1 : cursor;
    // insertion is a sequential copy
    task insert(input [2:0] count, input [7:0] a, b, c);
        begin
            if (length + count > 60) begin
                status <= 4;
                changed <= 1;
            end
            else begin
                begin_at <= put_at;
                insert_count <= count;
                insert0 <= a;
                insert1 <= b;
                insert2 <= c;
                edit_kind <= 0;
                new_length <= length + count;
                new_cursor <= put_at + 1;
                i <= 0;
                state <= BUILD;
                status <= 0;
                accepted <= 0;
            end
        end
    endtask

    // delete a range of tokens
    task remove_range(input [6:0] first, last);
        begin
            begin_at <= first;
            finish_at <= last;
            new_length <= length - (last - first);
            new_cursor <= first;
            edit_kind <= 1;
            i <= 0;
            state <= BUILD;
            status <= 0;
            accepted <= 0;
        end
    endtask

    always @ (posedge clk) begin
        changed <= 0;
        submit <= 0;
        if (reset) begin
            length <= 0;
            cursor <= 0;
            slot <= 0;
            status <= 0;
            accepted <= 0;
            i <= 0;
            depth <= 0;
            max_depth <= 0;
            state <= REBUILD;
            export_length <= 0;
            for (n = 0; n < 7; n = n + 1) begin
                saved_len[n] <= 0;
                saved_cur[n] <= 0;
            end
        end
        else case (state)
            IDLE: if (event_valid && !display_busy) begin
                case (event_code)
                    // cursor keys
                    `LEFT: begin
                        if (cursor != 0) cursor <= cursor - 1'b1;
                        changed <= 1;
                    end
                    `RIGHT: begin
                        if (cursor < length) cursor <= cursor + 1'b1;
                        changed <= 1;
                    end
                    `HOME: begin
                        cursor <= 0;
                        changed <= 1;
                    end
                    `ENDKEY: begin
                        cursor <= length;
                        changed <= 1;
                    end
                    `UP, `DOWN, `TAB: begin
                        group <= parent[cursor];
                        nav_key <= event_code;
                        state <= NAV;
                    end
                    `CLEAR: begin
                        length <= 0;
                        cursor <= 0;
                        i <= 0;
                        depth <= 0;
                        max_depth <= 0;
                        state <= REBUILD;
                        accepted <= 0;
                        status <= 0;
                    end
                    `BACK: if (cursor != 0) begin
                        if (closing(token[cursor - 1]) || token[cursor - 1] == `BAR) begin
                            cursor <= cursor - 1;
                            changed <= 1;
                        end
                        else if (opening(token[cursor - 1])) begin
                            // backspace removes an empty template
                            if (mate[cursor - 1] == cursor || (token[cursor - 1] == `FRAC &&
                                mate[cursor - 1] == cursor + 1)) remove_range(cursor - 1,
                                    mate[cursor - 1] + 7'd1);
                            else begin
                                cursor <= cursor - 1;
                                changed <= 1;
                            end
                        end
                        else remove_range(cursor - 1, cursor);
                    end
                    `DELETE: if (cursor < length) begin
                        if (opening(token[cursor])) remove_range(cursor, mate[cursor] + 7'd1);
                        else if (closing(token[cursor]) || token[cursor] == `BAR) begin
                            cursor <= cursor + 1;
                            changed <= 1;
                        end
                        else remove_range(cursor, cursor + 1);
                    end
                    // send the formula to the parser
                    `ENTER: begin
                        i <= 0;
                        export_count <= 0;
                        expansion <= 0;
                        accepted <= 0;
                        status <= 6;
                        state <= EXPORT;
                    end
                    "/": begin
                        if (length > 57) begin
                            status <= 4;
                            changed <= 1;
                        end
                        else if (max_depth >= 4) begin
                            status <= 5;
                            changed <= 1;
                        end
                        else begin
                            finish_at <= cursor;
                            begin_at <= cursor;
                            i <= cursor;
                            state <= FIND_BASE;
                            accepted <= 0;
                            status <= 0;
                        end
                    end
                    "^": if (max_depth >= 4) begin
                        status <= 5;
                        changed <= 1;
                    end
                    else insert(2, `POWER, `PEND, 0);
                    ")": begin
                        group <= parent[cursor];
                        nav_key <= ")";
                        state <= NAV;
                    end
                    default: begin
                        if (event_code >= 8'hB0 && event_code <= 8'hB6) begin
                            if (event_code - 8'hB0 != slot) begin
                                target_slot <= event_code - 8'hB0;
                                i <= 0;
                                state <= SAVE;
                                saved_len[slot] <= length;
                                saved_cur[slot] <= cursor;
                                accepted <= 0;
                                status <= 0;
                            end
                        end
                        else if (opening(event_code)) begin
                            if (max_depth >= 4) begin
                                status <= 5;
                                changed <= 1;
                            end
                            else insert(2, event_code, ")", 0);
                        end
                        else if (digit(event_code) || event_code == "x" || event_code == "y" ||
                            event_code == "z" || event_code == "+" || event_code == "-" ||
                                event_code == "*" || event_code == "=" || event_code == 8'h8B ||
                                    event_code == 8'h8C) insert(1, event_code, 0, 0);
                    end
                endcase
            end
            // find the preceding operand
            FIND_BASE: begin
                if (i == 0) begin
                    begin_at <= 0;
                    state <= BUILD;
                    i <= 0;
                    edit_kind <= 2;
                    new_length <= length + 3;
                    new_cursor <= finish_at == 0 ? 1 : finish_at + 2;
                end
                else if (closing(token[i - 1])) begin
                    if (token[i - 1] == `PEND) i <= mate[i - 1];
                    else begin
                        begin_at <= mate[i - 1];
                        new_cursor <= finish_at + 2;
                        new_length <= length + 3;
                        edit_kind <= 2;
                        i <= 0;
                        state <= BUILD;
                    end
                end
                else if (digit(token[i - 1])) begin
                    if (i > 1 && digit(token[i - 2])) i <= i - 1;
                    else begin
                        begin_at <= i - 1;
                        new_cursor <= finish_at + 2;
                        new_length <= length + 3;
                        edit_kind <= 2;
                        i <= 0;
                        state <= BUILD;
                    end
                end
                else begin
                    if (token[i - 1] == "x" || token[i - 1] == "y" || token[i - 1] == "z" ||
                        token[i - 1] == 8'h8B || token[i - 1] == 8'h8C) begin_at <= i - 1;
                    else begin_at <= i;
                    new_cursor <= (i == finish_at && !(token[i - 1] == "x" || token[i - 1] == "y" ||
                        token[i - 1] == "z" || token[i - 1] == 8'h8B ||
                            token[i - 1] == 8'h8C)) ? i + 1 : finish_at + 2;
                    new_length <= length + 3;
                    edit_kind <= 2;
                    i <= 0;
                    state <= BUILD;
                end
            end
            // make the new line in temporary
            BUILD: begin
                if (i == new_length) begin
                    i <= 0;
                    state <= COPY;
                end
                else begin
                    if (edit_kind == 0) begin
                        if (i < begin_at) temporary[i] <= token[i];
                        else if (i < begin_at + insert_count) temporary[i] <= i == begin_at
                            ? insert0 : i == begin_at + 1 ? insert1 : insert2;
                        else temporary[i] <= token[i - insert_count];
                    end
                    else if (edit_kind == 1) temporary[i] <= i < begin_at ? token[i]
                        : token[i + finish_at - begin_at];
                    else begin
                        if (i < begin_at) temporary[i] <= token[i];
                        else if (i == begin_at) temporary[i] <= `FRAC;
                        else if (i <= finish_at) temporary[i] <= token[i - 1];
                        else if (i == finish_at + 1) temporary[i] <= `BAR;
                        else if (i == finish_at + 2) temporary[i] <= `FEND;
                        else temporary[i] <= token[i - 3];
                    end
                    i <= i + 1;
                end
            end
            // copy it back one token per clock
            COPY: if (i == new_length) begin
                length <= new_length;
                cursor <= new_cursor;
                i <= 0;
                depth <= 0;
                max_depth <= 0;
                state <= REBUILD;
            end
            else begin
                token[i] <= temporary[i];
                i <= i + 1;
            end
            // rebuild brackets and groups after edits
            REBUILD: begin
                parent[i] <= depth == 0 ? 6'd63 : stack[depth - 1];
                if (i == length) state <= FINISH;
                else begin
                    if (opening(token[i])) begin
                        stack[depth] <= i;
                        depth <= depth + 1;
                        if (depth + 1 > max_depth) max_depth <= depth + 1;
                    end
                    else if (token[i] == `BAR) middle[stack[depth - 1]] <= i;
                    else if (closing(token[i])) begin
                        mate[stack[depth - 1]] <= i;
                        mate[i] <= stack[depth - 1];
                        depth <= depth - 1;
                    end
                    i <= i + 1;
                end
            end
            FINISH: begin
                changed <= 1;
                state <= IDLE;
            end
            // up and down inside a fraction
            NAV: begin
                if (group == 63) begin
                    if (nav_key == `TAB) cursor <= length;
                    state <= FINISH;
                end
                else if (token[group] == `FRAC) begin
                    if (nav_key == `UP) cursor <= group + 1;
                    else if (nav_key == `DOWN) cursor <= middle[group] + 1;
                    else if (nav_key == `TAB && cursor <= middle[group]) cursor <= middle[group] + 1;
                    else cursor <= mate[group] + 1;
                    state <= FINISH;
                end
                else if (nav_key == `TAB || nav_key == ")") begin
                    cursor <= mate[group] + 1;
                    state <= FINISH;
                end
                else if (token[group] == `POWER && nav_key == `DOWN) begin
                    cursor <= mate[group] + 1;
                    state <= FINISH;
                end
                else group <= parent[group];
            end
            // keep this slot before switching
            SAVE: begin
                saved[{slot, 6'b0} + i] <= token[i];    // slot * 64 + i
                if (i == 63) begin
                    i <= 0;
                    slot <= target_slot;
                    length <= saved_len[target_slot];
                    cursor <= saved_cur[target_slot];
                    state <= LOAD;
                end
                else i <= i + 1;
            end
            // bring the new slot back
            LOAD: begin
                token[i] <= saved[{slot, 6'b0} + i];
                if (i == 63) begin
                    i <= 0;
                    depth <= 0;
                    max_depth <= 0;
                    state <= REBUILD;
                end
                else i <= i + 1;
            end
            // turn markers into plain tokens
            EXPORT: begin
                if (i == length) begin
                    export_length <= export_count;
                    submit <= 1;
                    state <= WAIT_PARSE;
                end
                else if (export_count >= 32) begin
                    status <= 3;
                    state <= FINISH;
                end
                else begin
                    exported[export_count] <= out_token;
                    export_count <= export_count + 1;
                    if (expansion + 1 == out_count) begin
                        expansion <= 0;
                        i <= i + 1;
                    end
                    else expansion <= expansion + 1;
                end
            end
            // the parser answers here
            WAIT_PARSE: if (parse_done) begin
                accepted <= !parse_bad && export_length != 0;
                status <= parse_no_draw ? 9 : parse_bad || export_length == 0 ? 2 : 1;
                state <= FINISH;
            end
            default: state <= IDLE;
        endcase
    end
endmodule
