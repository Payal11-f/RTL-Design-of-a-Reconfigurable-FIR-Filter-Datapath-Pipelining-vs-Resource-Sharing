

# Reconfigurable FIR Filter in Verilog: Pipelining vs Resource Sharing

Objective: To design and compare pipelined and resource-shared reconfigurable FIR filters in Verilog, and study the trade-off between speed and area.

FIR filters are widely used in communication and multimedia chips for tasks such as noise reduction and channel equalization. In this project, I designed the same filter in two ways. The pipelined design uses many multipliers in parallel for high throughput, while the resource-shared design reuses one multiplier to save area. In both designs, the number of taps and the coefficients can be changed while the filter is running.

I simulated both designs in Icarus Verilog on EDA Playground and checked that their outputs match. I synthesized them with Yosys and OpenLane (SKY130) and compare their area, maximum clock frequency and power.

## Contents

- [What is an FIR filter?](#what-is-an-fir-filter)
- [Why two designs?](#why-two-designs)
- [Design 1: Pipelined](#design-1-pipelined)
- [Design 2: Resource-shared](#design-2-resource-shared)
- [Comparison](#comparison)
- [Changing the filter while it runs](#changing-the-filter-while-it-runs)
- [Simulation result](#simulation-result)


## What is an FIR filter?

A filter cleans up or changes a signal, for example by removing noise from a sensor reading or adjusting the bass in music.

FIR means **Finite Impulse Response**. Each output is made from only the last few input samples. Every sample is multiplied by a fixed weight, and the results are added:

```
y[n] = h[0]*x[n] + h[1]*x[n-1] + h[2]*x[n-2] + ... + h[L-1]*x[n-L+1]
```

| Symbol | Meaning |
|---|---|
| `x[n]` | The newest input sample |
| `x[n-1]` | The sample before it |
| `h[k]` | A coefficient (weight) |
| `L` | The number of taps, which is how many samples are used |
| `y[n]` | The output |

**Small example:** a sensor reads 10, 10, 10, **50**. The 50 is a noise spike. With 4 taps and every coefficient equal to 0.25, the output is (10 + 10 + 10 + 50) / 4 = **20**, so the spike becomes much smaller.

FIR filters are always stable because the output is never fed back to the input. They are widely used in communication, audio and sensor systems.

## Why two designs?

A 16-tap filter needs 16 multiplications for every output, and a multiplier is one of the largest blocks in the circuit. This leaves a choice:

- Use 16 multipliers and finish the work quickly.
- Use 1 multiplier and take more clock cycles.

This is the **speed vs area trade-off** in chip design. A fast communication system needs speed, while a small battery-powered sensor needs low area. Building both designs lets me measure what is gained and what is lost.

## Design 1: Pipelined

Every tap has its own multiplier. The work is divided into stages with registers between them, like an assembly line. A new sample enters on every clock while the earlier samples are still being processed.

![Pipelined datapath](images/pipelined_datapath.png)

| Stage | Work |
|---|---|
| 1 | Store the new sample |
| 2 | Multiply all 16 taps at the same time |
| 3 to 6 | Add the products in pairs: 16 → 8 → 4 → 2 → 1 |
| 7 | Round the result and give the output |

**Why use pipelining?** Without registers in between, the signal would have to pass through the multiplier and all the adders in a single clock, so the clock would have to be slow. With pipelining, each clock has to cover only one stage.

## Design 2: Resource-shared

There is only one multiplier. A counter `k` selects one sample and its coefficient, and the product is added to a running sum. This repeats until all the taps are done.

![Resource-shared datapath](images/shared_datapath.png)

A state machine with four states controls the work:

![State machine](images/shared_fsm.png)

| State | Clocks | Work |
|---|---|---|
| IDLE | 1 | Take a new sample |
| RUN | L | Multiply one tap per clock |
| DRAIN | 1 | Add the last product |
| ROUND | 1 | Round the result and give the output |

One sample therefore takes **L + 3 clocks**, which is 19 clocks for 16 taps.

**Why use resource sharing?** Many signals are slow. An audio or sensor sample arrives after thousands of clocks, so there is enough time to reuse one multiplier and save area.

## Comparison

Values are for 16 taps, 16-bit samples and 16-bit coefficients.

| | Pipelined | Resource-shared |
|---|---|---|
| Multipliers | 16 | 1 |
| Adders for the sum | 15 | 1 |
| Clocks per sample | 1 | 19 |
| Latency | 7 clocks | 19 clocks |
| Speed at a 100 MHz clock | 100 million samples/s | 5.26 million samples/s |
| Best for | High-speed communication | Audio, sensors, low-area chips |

These numbers come from the architecture, and 100 MHz is a target clock. Measured area, maximum frequency and power on the SKY130 process will be added after synthesis and layout.

## Changing the filter while it runs

The new coefficients are first written into a waiting set (`h_new`), so the running filter is not disturbed. One signal then copies all of them into the set in use (`h`) on a single clock edge. No output mixes old and new coefficients.

1. Write each coefficient using `cfg_we`, `cfg_addr` and `cfg_data`.
2. Set the number of taps on `cfg_taps` and pulse `cfg_commit` for one clock.
3. If `cfg_busy` is high, wait for it to go low before writing again.

## Simulation result

I simulated both designs together in Icarus Verilog on EDA Playground.
<img width="1913" height="651" alt="image" src="https://github.com/user-attachments/assets/b13996e5-37ed-4f67-b514-1152f334ee84" />


![Simulation waveform](images/waveform.png)

Signals starting with `p_` belong to the pipelined design, and signals starting with `s_` belong to the shared design.

| Test | Coefficients | Input | Output of both designs |
|---|---|---|---|
| 1: four taps | 0.5, 0.25, 0.125, 0.0625 | 16384, then zeros | 8192, 4096, 2048, 1024, 0, 0 |
| 2: changed to two taps without a reset | 0.5, 0.5 | 1000, 1000, 1000 | 500, 1000, 1000 |

What the waveform shows:

- `p_data` and `s_data` have the same values, so both designs calculate the same filter.
- `s_ready` goes low while the shared design is busy, but `p_ready` always stays high.
- After changing to two taps, the shared design finishes first (5 clocks instead of 7), because it has fewer taps to calculate.



## Project files

```
rtl/
  fir_pipelined.v              Design 1
  fir_shared.v                 Design 2
tb/
  tb_fir_smoke.v  Testbench for both designs
  tb_fir_full.v    Full self-checking testbench
docs/
  FIR_Filter_Specification.pdf Detailed specification
images/                        Diagrams and waveform
```
## Testbenches

| File | Purpose |
|---|---|
| **`tb/tb_fir_full.v`** (main) | Full self-checking test of both designs: 7 tests, 1,889 samples |
| `tb/tb_fir_smoke.v` | Quick check with 9 outputs, useful after a small code change |

**Start with `tb_fir_full.v`.** It calculates the correct answer for every sample and compares it with both designs.

Both designs use the same parameters:

| Parameter | Default | Allowed values | Meaning |
|---|---|---|---|
| `N_TAPS` | 16 | 4, 8, 16, 32 | Maximum number of taps |
| `ADDR_W` | 4 | 2, 3, 4, 5 | log2 of `N_TAPS`, changed together with it |
| `DATA_W` | 16 | 8 to 16 | Sample width in bits |
| `COEF_W` | 16 | 8 to 16 | Coefficient width in bits |

## Synthesis result: resource-shared design

I synthesized the 16-tap resource-shared design with Yosys for the SKY130 process,
using LibreLane (the successor to OpenLane 2) with a 20 ns clock (50 MHz).

| | Resource-shared (16 taps) |
|---|---|
| Multipliers | 1 |
| Standard cells | 4,180 |
| Cell area | 56,448 µm² |
| Estimated power | 2.25 mW |
| Latches / unmapped cells | 0 / 0 |

### Timing before layout

| Corner | Worst setup slack | Result |
|---|---|---|
| Fast (-40 °C, 1.95 V) | 4.96 ns | Met |
| Typical (25 °C, 1.80 V) | 0.89 ns | Met |
| Slow (100 °C, 1.60 V) | -7.97 ns | Not met yet |

Slack is the spare time left in a clock cycle. A negative value means that a signal
arrives too late. In the slow corner, 885 of the 890 late paths start at the inputs
and only 5 are between registers. Buffers have not been added at this stage, so I
will check the timing again after layout.

These are estimates after synthesis, not final layout results. The pipelined design
will be added next for comparison.

Full data: [shared_synthesis.json](results/shared_synthesis.json)
