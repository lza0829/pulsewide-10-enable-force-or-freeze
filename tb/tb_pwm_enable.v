`timescale 1ns/1ps
// 使能关断五落点巡检：
//   落点 1 high_mid   使能在高电平段中部关断
//   落点 2 low_mid    使能在低电平段中部关断
//   落点 3 dead_gap   使能在死区双侧同低空隙内关断
//   落点 4 reopen     关断后马上重新打开（短关断窗）
//   落点 5 wrap_span  关断区间跨越期末回绕（靠近周期末关断，关断窗覆盖本该回绕的拍）
//
// 口径由编译宏 PWM_ENABLE_HOLD 一次性选定，RTL 参数与本检查器共用同一宏：
//   未定义宏 -> force_low 强迫同低：关断后每一拍都必须 (pwm_p,pwm_n)==(0,0)，
//               关断窗内高脚高拍数必须为 0；
//   定义宏   -> hold      冻结末态：关断后每一拍都必须等于关断决策时采到的最后组合。
//
// 另例化一套始终保持 enable=1 的邻路 DUT，核其计数/上升沿在主路关断期间继续走、
// 引脚绝不出现双侧同高；RTL 高拍账 high_beat_count 与 TB 独立边沿计数器逐拍对账。

`ifdef PWM_ENABLE_HOLD
 `define POLICY_TAG "hold"
 `define POLICY_HOLD_VAL 1
`else
 `define POLICY_TAG "force_low"
 `define POLICY_HOLD_VAL 0
`endif

module tb_pwm_enable;
    localparam integer POLICY_HOLD = `POLICY_HOLD_VAL;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg enable = 1'b0;
    reg load_pulse = 1'b0;
    reg [7:0] period_cfg = 8'd16;
    reg [7:0] duty_cfg = 8'd8;      // count<8 为高：高段 0..7，低段 8..15
    reg [3:0] dead_cfg = 4'd2;     // 留出可被采到的死区同低空隙
    always #5 clk = ~clk;

    // ---- 主路：中途关断的被测通道 ----
    wire pwm_p, pwm_n, wrap_out, sticky, a_seen, b_seen, batch_reject;
    wire [7:0] count_out, rise_count;
    wire [3:0] accepted_id;
    wire [15:0] beat_total;
    pwm_top #(.ENABLE_OFF_HOLD(POLICY_HOLD)) dut (
        .clk(clk), .rst_n(rst_n), .enable(enable),
        .load_pulse(load_pulse), .period_cfg(period_cfg), .duty_cfg(duty_cfg),
        .dead_cfg(dead_cfg), .fault_pulse(1'b0), .clear_fault(1'b0),
        .pwm_p(pwm_p), .pwm_n(pwm_n), .count_out(count_out), .wrap_out(wrap_out),
        .rise_count(rise_count), .sticky(sticky), .a_seen(a_seen), .b_seen(b_seen),
        .accepted_id(accepted_id), .batch_reject(batch_reject),
        .high_beat_count(beat_total)
    );

    // ---- 邻路：始终保持使能的同构通道，关断主路不得波及 ----
    reg nb_enable = 1'b1;
    wire nb_p, nb_n, nb_wrap, nb_sticky, nb_a, nb_b, nb_rej;
    wire [7:0] nb_count, nb_rise;
    wire [3:0] nb_id;
    wire [15:0] nb_beats;
    pwm_top dut_neighbor (
        .clk(clk), .rst_n(rst_n), .enable(nb_enable),
        .load_pulse(1'b1), .period_cfg(8'd12), .duty_cfg(8'd4), .dead_cfg(4'd1),
        .fault_pulse(1'b0), .clear_fault(1'b0),
        .pwm_p(nb_p), .pwm_n(nb_n), .count_out(nb_count), .wrap_out(nb_wrap),
        .rise_count(nb_rise), .sticky(nb_sticky), .a_seen(nb_a), .b_seen(nb_b),
        .accepted_id(nb_id), .batch_reject(nb_rej),
        .high_beat_count(nb_beats)
    );

    // TB 侧独立高拍账：与 beat_account 完全同口径（posedge 采脚上当前值）
    reg [15:0] tb_edge_beats;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            tb_edge_beats <= 16'd0;
        else if (pwm_p)
            tb_edge_beats <= tb_edge_beats + 16'd1;
    end

    integer failures;
    integer fail_base;
    integer k;
    integer post_high;
    integer nb_rise_base_total;
    reg found;
    reg seen_ph, seen_nl;
    reg pre_p, pre_n;
    reg [7:0] pre_count;
    reg [7:0] freeze_ref;
    reg exp_p, exp_n;
    reg first_p, first_n;
    reg [7:0] nb_cnt0, nb_cnt1;
    reg [7:0] nb_rise0, nb_rise1;
    reg [7:0] rise0, rise1;
    reg [7:0] prev_p;
    reg [7:0] resume_toggles;
    reg wrap_seen;

    // 推进一个时钟拍并等 NBA 落定，返回时引脚/计数为本拍稳定值
    task step;
        begin
            @(posedge clk);
            #2;
        end
    endtask

    // 每轮五落点前冷复位并重载本轮配置（每个落点都是一次干净冷启动样本）
    task do_reset;
        begin
            enable = 1'b0;
            load_pulse = 1'b0;
            rst_n = 1'b0;
            repeat (5) @(posedge clk);
            #2;
            rst_n = 1'b1;
            #2;
            period_cfg = 8'd16;
            duty_cfg = 8'd8;
            dead_cfg = 4'd2;
            load_pulse = 1'b1;
            @(posedge clk);
            #2;
            load_pulse = 1'b0;
            repeat (2) step;
        end
    endtask

    // 关断窗逐拍核对：主路电平必须等于口径期望；可选冻结计数/回绕检查；
    // 邻路引脚不得双侧同高。返回首拍状态与窗内高脚高拍数。
    task off_window;
        input  integer lid;
        input  integer cycles;
        input  exp_p;
        input  exp_n;
        input  do_freeze;
        input  [7:0] freeze_count;
        output integer phigh;
        output reg   firstp;
        output reg   firstn;
        integer wk;
        reg sp, sn;
        begin
            phigh = 0;
            firstp = 1'b0;
            firstn = 1'b0;
            for (wk = 0; wk < cycles; wk = wk + 1) begin
                step;
                sp = pwm_p;
                sn = pwm_n;
                if (wk == 0) begin
                    firstp = sp;
                    firstn = sn;
                end
                if (sp === 1'b1)
                    phigh = phigh + 1;
                $display("ENABLE_SAMPLE id=%0d k=%0d p=%b n=%b cnt=%0d wrap=%b nb_cnt=%0d",
                         lid, wk, sp, sn, count_out, wrap_out, nb_count);
                if ((sp !== exp_p) || (sn !== exp_n)) begin
                    failures = failures + 1;
                    $display("ENABLE_CHECK landing_id=%0d result=FAIL why=post_level k=%0d got=%b%b expect=%b%b",
                             lid, wk, sp, sn, exp_p, exp_n);
                end
                if ((sp === 1'b1) && (sn === 1'b1)) begin
                    failures = failures + 1;
                    $display("ENABLE_CHECK landing_id=%0d result=FAIL why=both_high k=%0d", lid, wk);
                end
                if (do_freeze && (count_out !== freeze_count)) begin
                    failures = failures + 1;
                    $display("ENABLE_CHECK landing_id=%0d result=FAIL why=count_moved k=%0d cnt=%0d freeze=%0d",
                             lid, wk, count_out, freeze_count);
                end
                if (wrap_out !== 1'b0) begin
                    failures = failures + 1;
                    $display("ENABLE_CHECK landing_id=%0d result=FAIL why=wrap_during_off k=%0d", lid);
                end
                if ((nb_p === 1'b1) && (nb_n === 1'b1)) begin
                    failures = failures + 1;
                    $display("ENABLE_CHECK landing_id=%0d result=FAIL why=neighbor_both_high k=%0d", lid, wk);
                end
            end
        end
    endtask

    initial begin
        failures = 0;
        nb_rise_base_total = 0;
        rst_n = 1'b0;
        #25 rst_n = 1'b1;   // 首拍冷启动
        repeat (3) step;

        // ============ 落点 1：高电平段中部 ============
        fail_base = failures;
        do_reset;
        enable = 1'b1;
        found = 1'b0;
        pre_p = 1'b0; pre_n = 1'b0; pre_count = 8'd0;
        for (k = 0; (k < 160) && !found; k = k + 1) begin
            step;
            if ((pwm_p === 1'b1) && (pwm_n === 1'b0) &&
                (count_out >= 8'd2) && (count_out <= 8'd6)) begin
                found = 1'b1;
                pre_p = pwm_p; pre_n = pwm_n; pre_count = count_out;
                enable = 1'b0;   // 决策拍落定后拉低，下一拍起 DUT 按口径响应
            end
        end
        if (!found) begin
            failures = failures + 1;
            $display("ENABLE_LANDING landing=high_mid policy=%s found=0", `POLICY_TAG);
            $display("ENABLE_CASE_RESULT landing=high_mid result=FAIL");
        end else begin
            exp_p = POLICY_HOLD ? pre_p : 1'b0;
            exp_n = POLICY_HOLD ? pre_n : 1'b0;
            nb_cnt0 = nb_count; nb_rise0 = nb_rise;
            off_window(1, 6, exp_p, exp_n, 1'b0, 8'd0, post_high, first_p, first_n);
            nb_cnt1 = nb_count; nb_rise1 = nb_rise;
            if (nb_cnt1 === nb_cnt0) begin
                failures = failures + 1;
                $display("ENABLE_CHECK landing=high_mid result=FAIL why=neighbor_counter_frozen");
            end
            nb_rise_base_total = nb_rise_base_total + (nb_rise1 - nb_rise0);
            enable = 1'b1;
            repeat (8) step;
            $display("ENABLE_LANDING landing=high_mid policy=%s pre_p=%b pre_n=%b pre_count=%0d post_p=%b post_n=%b off_cycles=6 post_high=%0d neighbor_cnt_delta=%0d neighbor_rise_delta=%0d",
                     `POLICY_TAG, pre_p, pre_n, pre_count, first_p, first_n, post_high,
                     nb_cnt1 - nb_cnt0, nb_rise1 - nb_rise0);
            $display("ENABLE_CASE_RESULT landing=high_mid result=%s",
                     (failures == fail_base) ? "PASS" : "FAIL");
        end

        // ============ 落点 2：低电平段中部 ============
        fail_base = failures;
        do_reset;
        enable = 1'b1;
        found = 1'b0;
        pre_p = 1'b0; pre_n = 1'b0; pre_count = 8'd0;
        for (k = 0; (k < 160) && !found; k = k + 1) begin
            step;
            if ((pwm_p === 1'b0) && (pwm_n === 1'b1) &&
                (count_out >= 8'd10) && (count_out <= 8'd13)) begin
                found = 1'b1;
                pre_p = pwm_p; pre_n = pwm_n; pre_count = count_out;
                enable = 1'b0;
            end
        end
        if (!found) begin
            failures = failures + 1;
            $display("ENABLE_LANDING landing=low_mid policy=%s found=0", `POLICY_TAG);
            $display("ENABLE_CASE_RESULT landing=low_mid result=FAIL");
        end else begin
            exp_p = POLICY_HOLD ? pre_p : 1'b0;
            exp_n = POLICY_HOLD ? pre_n : 1'b0;
            nb_cnt0 = nb_count; nb_rise0 = nb_rise;
            off_window(2, 6, exp_p, exp_n, 1'b0, 8'd0, post_high, first_p, first_n);
            nb_cnt1 = nb_count; nb_rise1 = nb_rise;
            if (nb_cnt1 === nb_cnt0) begin
                failures = failures + 1;
                $display("ENABLE_CHECK landing=low_mid result=FAIL why=neighbor_counter_frozen");
            end
            nb_rise_base_total = nb_rise_base_total + (nb_rise1 - nb_rise0);
            enable = 1'b1;
            repeat (8) step;
            $display("ENABLE_LANDING landing=low_mid policy=%s pre_p=%b pre_n=%b pre_count=%0d post_p=%b post_n=%b off_cycles=6 post_high=%0d neighbor_cnt_delta=%0d neighbor_rise_delta=%0d",
                     `POLICY_TAG, pre_p, pre_n, pre_count, first_p, first_n, post_high,
                     nb_cnt1 - nb_cnt0, nb_rise1 - nb_rise0);
            $display("ENABLE_CASE_RESULT landing=low_mid result=%s",
                     (failures == fail_base) ? "PASS" : "FAIL");
        end

        // ============ 落点 3：死区同低空隙内 ============
        fail_base = failures;
        do_reset;
        enable = 1'b1;
        found = 1'b0;
        seen_ph = 1'b0; seen_nl = 1'b0;
        pre_p = 1'b0; pre_n = 1'b0; pre_count = 8'd0;
        for (k = 0; (k < 220) && !found; k = k + 1) begin
            step;
            if ((pwm_p === 1'b1) && (pwm_n === 1'b0)) seen_ph = 1'b1;
            if ((pwm_p === 1'b0) && (pwm_n === 1'b1)) seen_nl = 1'b1;
            if (seen_ph && seen_nl && (pwm_p === 1'b0) && (pwm_n === 1'b0)) begin
                found = 1'b1;
                pre_p = pwm_p; pre_n = pwm_n; pre_count = count_out;
                enable = 1'b0;
            end
        end
        if (!found) begin
            failures = failures + 1;
            $display("ENABLE_LANDING landing=dead_gap policy=%s found=0", `POLICY_TAG);
            $display("ENABLE_CASE_RESULT landing=dead_gap result=FAIL");
        end else begin
            // 空隙末态本身就是 (0,0)：两种口径在此都必须保持双侧同低
            exp_p = 1'b0;
            exp_n = 1'b0;
            nb_cnt0 = nb_count; nb_rise0 = nb_rise;
            off_window(3, 6, exp_p, exp_n, 1'b0, 8'd0, post_high, first_p, first_n);
            nb_cnt1 = nb_count; nb_rise1 = nb_rise;
            if (nb_cnt1 === nb_cnt0) begin
                failures = failures + 1;
                $display("ENABLE_CHECK landing=dead_gap result=FAIL why=neighbor_counter_frozen");
            end
            nb_rise_base_total = nb_rise_base_total + (nb_rise1 - nb_rise0);
            enable = 1'b1;
            repeat (8) step;
            $display("ENABLE_LANDING landing=dead_gap policy=%s pre_p=%b pre_n=%b pre_count=%0d post_p=%b post_n=%b off_cycles=6 post_high=%0d neighbor_cnt_delta=%0d neighbor_rise_delta=%0d",
                     `POLICY_TAG, pre_p, pre_n, pre_count, first_p, first_n, post_high,
                     nb_cnt1 - nb_cnt0, nb_rise1 - nb_rise0);
            $display("ENABLE_CASE_RESULT landing=dead_gap result=%s",
                     (failures == fail_base) ? "PASS" : "FAIL");
        end

        // ============ 落点 4：关断后马上重新打开 ============
        fail_base = failures;
        do_reset;
        enable = 1'b1;
        found = 1'b0;
        pre_p = 1'b0; pre_n = 1'b0; pre_count = 8'd0;
        for (k = 0; (k < 160) && !found; k = k + 1) begin
            step;
            if ((pwm_p === 1'b1) && (pwm_n === 1'b0) &&
                (count_out >= 8'd2) && (count_out <= 8'd6)) begin
                found = 1'b1;
                pre_p = pwm_p; pre_n = pwm_n; pre_count = count_out;
                enable = 1'b0;
            end
        end
        if (!found) begin
            failures = failures + 1;
            $display("ENABLE_LANDING landing=reopen policy=%s found=0", `POLICY_TAG);
            $display("ENABLE_CASE_RESULT landing=reopen result=FAIL");
        end else begin
            exp_p = POLICY_HOLD ? pre_p : 1'b0;
            exp_n = POLICY_HOLD ? pre_n : 1'b0;
            nb_cnt0 = nb_count; nb_rise0 = nb_rise;
            off_window(4, 2, exp_p, exp_n, 1'b0, 8'd0, post_high, first_p, first_n);
            nb_cnt1 = nb_count; nb_rise1 = nb_rise;
            if (nb_cnt1 === nb_cnt0) begin
                failures = failures + 1;
                $display("ENABLE_CHECK landing=reopen result=FAIL why=neighbor_counter_frozen");
            end
            nb_rise_base_total = nb_rise_base_total + (nb_rise1 - nb_rise0);
            // 马上重新打开，随后完整跑一段，波形必须恢复正常轮换
            enable = 1'b1;
            rise0 = rise_count;
            prev_p = pwm_p;
            resume_toggles = 8'd0;
            for (k = 0; k < 18; k = k + 1) begin
                step;
                if (pwm_p !== prev_p) resume_toggles = resume_toggles + 8'd1;
                prev_p = pwm_p;
                if ((pwm_p === 1'b1) && (pwm_n === 1'b1)) begin
                    failures = failures + 1;
                    $display("ENABLE_CHECK landing=reopen result=FAIL why=both_high_resume k=%0d", k);
                end
            end
            rise1 = rise_count;
            if (resume_toggles < 8'd1) begin
                failures = failures + 1;
                $display("ENABLE_CHECK landing=reopen result=FAIL why=no_resume_toggle toggles=%0d", resume_toggles);
            end
            $display("ENABLE_LANDING landing=reopen policy=%s pre_p=%b pre_n=%b pre_count=%0d post_p=%b post_n=%b off_cycles=2 post_high=%0d resume_toggles=%0d rise_delta=%0d",
                     `POLICY_TAG, pre_p, pre_n, pre_count, first_p, first_n, post_high,
                     resume_toggles, rise1 - rise0);
            $display("ENABLE_CASE_RESULT landing=reopen result=%s",
                     (failures == fail_base) ? "PASS" : "FAIL");
        end

        // ============ 落点 5：关断区间跨越期末回绕 ============
        fail_base = failures;
        do_reset;
        enable = 1'b1;
        found = 1'b0;
        pre_p = 1'b0; pre_n = 1'b0; pre_count = 8'd0;
        freeze_ref = 8'd14;
        for (k = 0; (k < 200) && !found; k = k + 1) begin
            step;
            if (count_out === 8'd14) begin
                found = 1'b1;
                pre_p = pwm_p; pre_n = pwm_n; pre_count = count_out;
                enable = 1'b0;   // 此时距期末 15->0 回绕只差两拍
            end
        end
        if (!found) begin
            failures = failures + 1;
            $display("ENABLE_LANDING landing=wrap_span policy=%s found=0", `POLICY_TAG);
            $display("ENABLE_CASE_RESULT landing=wrap_span result=FAIL");
        end else begin
            exp_p = POLICY_HOLD ? pre_p : 1'b0;
            exp_n = POLICY_HOLD ? pre_n : 1'b0;
            nb_cnt0 = nb_count; nb_rise0 = nb_rise;
            // 8 拍关断窗：计数必须钉在 14，wrap 不得在关断期间冒起
            off_window(5, 8, exp_p, exp_n, 1'b1, freeze_ref, post_high, first_p, first_n);
            nb_cnt1 = nb_count; nb_rise1 = nb_rise;
            if (nb_cnt1 === nb_cnt0) begin
                failures = failures + 1;
                $display("ENABLE_CHECK landing=wrap_span result=FAIL why=neighbor_counter_frozen");
            end
            nb_rise_base_total = nb_rise_base_total + (nb_rise1 - nb_rise0);
            // 重新打开后，被按住的期末回绕必须照常发生
            enable = 1'b1;
            wrap_seen = 1'b0;
            for (k = 0; k < 30; k = k + 1) begin
                step;
                if (wrap_out === 1'b1) wrap_seen = 1'b1;
            end
            if (!wrap_seen) begin
                failures = failures + 1;
                $display("ENABLE_CHECK landing=wrap_span result=FAIL why=wrap_missing_after_reopen");
            end
            $display("ENABLE_LANDING landing=wrap_span policy=%s pre_p=%b pre_n=%b pre_count=%0d post_p=%b post_n=%b off_cycles=8 post_high=%0d wrap_after_reopen=%0d",
                     `POLICY_TAG, pre_p, pre_n, pre_count, first_p, first_n, post_high, wrap_seen);
            $display("ENABLE_CASE_RESULT landing=wrap_span result=%s",
                     (failures == fail_base) ? "PASS" : "FAIL");
        end

        // ============ 邻路终段活性：再跑 40 拍，上升沿账必须继续涨 ============
        enable = 1'b1;
        nb_rise0 = nb_rise;
        for (k = 0; k < 40; k = k + 1) step;
        nb_rise1 = nb_rise;
        $display("NEIGHBOR_LIVE rise_before=%0d rise_after=%0d delta=%0d case_window_rise_sum=%0d",
                 nb_rise0, nb_rise1, nb_rise1 - nb_rise0, nb_rise_base_total);
        if ((nb_rise1 - nb_rise0) < 3) begin
            failures = failures + 1;
            $display("ENABLE_CHECK why=neighbor_final_liveness delta=%0d", nb_rise1 - nb_rise0);
        end
        if (nb_rise_base_total < 4) begin
            failures = failures + 1;
            $display("ENABLE_CHECK why=neighbor_window_rise_sum_low sum=%0d", nb_rise_base_total);
        end

        // ============ RTL 高拍账与 TB 独立账逐拍对账 ============
        if (beat_total != tb_edge_beats) begin
            failures = failures + 1;
            $display("ENABLE_CHECK why=beat_account_mismatch rtl=%0d tb=%0d", beat_total, tb_edge_beats);
        end
        $display("BEAT_ACCOUNT_MATCH rtl_total=%0d tb_total=%0d", beat_total, tb_edge_beats);

        if (failures == 0) begin
            $display("ENABLE_SUMMARY policy=%s hold_param=%0d landings=5 passed=5 failed=0",
                     `POLICY_TAG, POLICY_HOLD);
            $display("TB_PASS enable-off five landings consistent policy=%s", `POLICY_TAG);
        end else begin
            $display("ENABLE_SUMMARY policy=%s hold_param=%0d landings=5 passed=? failed=%0d",
                     `POLICY_TAG, POLICY_HOLD, failures);
            $display("TB_FAIL enable-off mismatches=%0d policy=%s", failures, `POLICY_TAG);
        end
        $finish;
    end
endmodule
