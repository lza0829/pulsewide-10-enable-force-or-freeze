// 使能关断钩：enable 拉低后，按选定口径接管对外高脚 pwm_p 与低脚 pwm_n。
//
// POLICY_HOLD = 1'b0  强迫同低（force_low）：
//   关断后的第一个时钟拍起，高低脚都被拉成安静同低 (0,0)；
//   高拍账只认真实高脚，因此关断后不再累加高拍，边沿页与占空对照天然对齐。
// POLICY_HOLD = 1'b1  冻结末态（hold_last）：
//   关断后的电平组合保持关断前最后一拍的 (pwm_p,pwm_n)，
//   不被强行拉成双侧同低；高脚若冻结为高，高拍账随脚继续记录同一末态。
//
// 全时序逻辑、带异步复位；关断分支只保持或赋常量，不产生组合锁存。
module enable_off #(
    parameter POLICY_HOLD = 1'b0
) (
    input  wire clk,
    input  wire rst_n,
    input  wire enable,
    input  wire live_p,   // 死区/整形后、使能未关断时的在跑高脚
    input  wire live_n,   // 死区/整形后、使能未关断时的在跑低脚
    output reg  pwm_p,    // 对外高侧引脚
    output reg  pwm_n     // 对外低侧引脚
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pwm_p <= 1'b0;
            pwm_n <= 1'b0;
        end else if (enable) begin
            // 使能开启：逐拍透传在跑波形（寄存一级，保证“末态”就是脚上最后一拍）
            pwm_p <= live_p;
            pwm_n <= live_n;
        end else if (POLICY_HOLD) begin
            // 冻结末态：显式保持关断前最后一拍的组合
            pwm_p <= pwm_p;
            pwm_n <= pwm_n;
        end else begin
            // 强迫同低：双侧安静同低
            pwm_p <= 1'b0;
            pwm_n <= 1'b0;
        end
    end
endmodule
