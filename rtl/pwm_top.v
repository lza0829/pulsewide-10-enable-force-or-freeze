`include "pwm_params.vh"
// 合装顶层：周期 + 占空 + 死区 + 边沿 + 使能关断钩 + 高拍账 + 四只旁钩
module pwm_top #(
    // 使能关断口径：0=强迫同低（关断即双侧安静同低）；1=冻结末态（保持最后一拍）
    parameter [0:0] ENABLE_OFF_HOLD = 1'b0
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       enable,
    input  wire       load_pulse,
    input  wire [7:0] period_cfg,
    input  wire [7:0] duty_cfg,
    input  wire [3:0] dead_cfg,
    input  wire       fault_pulse,
    input  wire       clear_fault,
    output wire       pwm_p,
    output wire       pwm_n,
    output wire [7:0] count_out,
    output wire       wrap_out,
    output wire [7:0] rise_count,
    output wire       sticky,
    output wire       a_seen,
    output wire       b_seen,
    output wire [3:0] accepted_id,
    output wire       batch_reject,
    output wire [15:0] high_beat_count
);
    wire [7:0] period_live;
    wire [7:0] duty_live;
    wire [7:0] count;
    wire       wrap;
    wire       raw_high;
    wire       out_high;
    wire       out_low;
    wire       live_p;
    wire       live_n;

    mid_reload u_mid (
        .clk(clk), .rst_n(rst_n), .load_pulse(load_pulse),
        .period_in(period_cfg), .duty_in(duty_cfg),
        .period_live(period_live), .duty_live(duty_live)
    );

    period_counter u_cnt (
        .clk(clk), .rst_n(rst_n), .enable(enable),
        .period(period_live), .count(count), .wrap(wrap)
    );

    duty_compare u_duty (
        .count(count), .duty(duty_live), .high(raw_high)
    );

    deadtime_insert u_dead (
        .clk(clk), .rst_n(rst_n), .raw_high(raw_high),
        .dead(dead_cfg), .out_high(out_high), .out_low(out_low)
    );

    pwm_shaper u_shape (
        .hi(out_high), .lo(out_low), .pwm_p(live_p), .pwm_n(live_n)
    );

    // 使能关断钩接入对外输出改写：关断口径在此一处决定脚上电平
    enable_off #(.POLICY_HOLD(ENABLE_OFF_HOLD)) u_enable_off (
        .clk(clk), .rst_n(rst_n), .enable(enable),
        .live_p(live_p), .live_n(live_n),
        .pwm_p(pwm_p), .pwm_n(pwm_n)
    );

    // 占空高拍账：对最终对外高脚计数，关断口径与边沿页由此对齐
    beat_account u_beat (
        .clk(clk), .rst_n(rst_n), .sample_p(pwm_p),
        .high_beat_count(high_beat_count)
    );

    edge_stamp u_edge (
        .clk(clk), .rst_n(rst_n), .sample(pwm_p), .rise_count(rise_count)
    );

    fault_sticky u_fault (
        .clk(clk), .rst_n(rst_n), .fault_pulse(fault_pulse),
        .clear(clear_fault), .sticky(sticky)
    );

    dual_channel u_dual (
        .clk(clk), .rst_n(rst_n), .a_high(pwm_p), .b_high(pwm_n),
        .a_seen(a_seen), .b_seen(b_seen)
    );

    batch_pack u_batch (
        .clk(clk), .rst_n(rst_n), .pack_id(4'd1), .pack_bad(1'b0),
        .accepted_id(accepted_id), .reject(batch_reject)
    );

    assign count_out = count;
    assign wrap_out = wrap;
endmodule
