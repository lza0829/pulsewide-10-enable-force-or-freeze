// 高拍账：按对外高脚 pwm_p 的逐拍电平累计高电平拍数。
//
// 占空对照的高拍数与高低边沿页观察的是同一根对外高脚；使能关断口径
// 先作用在 enable_off 的引脚上，本账再对引脚计数，所以两种口径下
// “关断后是否继续累加高拍”都与关断后引脚电平严格一致，不会对不上账。
//
// 纯时序计数器 + 异步复位，无锁存推断。
module beat_account (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sample_p,
    output reg  [15:0] high_beat_count
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            high_beat_count <= 16'd0;
        else if (sample_p)
            high_beat_count <= high_beat_count + 16'd1;
    end
endmodule
