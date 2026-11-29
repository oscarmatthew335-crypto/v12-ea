# V11 Reversion Backtest EA (`TVR_V11_HOOK` MQL5 Port)

Backtest-only MetaTrader 5 Expert Advisor and verification suite for the **V11 reversion system** (`TVR_V11_HOOK.pine` with live `TVR_MASTER_ENGINE` settings), evaluated across 4 slow FX crosses (`EURCHF`, `EURAUD`, `CADCHF`, `NZDCAD`) and 2 controls (`XAUUSD`, `US30`) on **H1** over **IC Markets Demo** (`ICMarketsSC-Demo`).

---

## 1. Repository Files & Architecture

| File | Purpose |
| --- | --- |
| [`V11_Channel.mqh`](V11_Channel.mqh) | Pure Pine-equivalent SuperSmoother (`mean_line`, `mean_range`), inner/outer bands, outer-band touch window, S1/S2 stop logic, fast incremental O(1) bar-stepper (`V11_InitIncremental` / `V11_StepIncremental`), and Mode A+S1 bar simulator (`V11_SimStepBar`). Reuses `../V12_Indicators.mqh` (`V12_TrueRange`, `V12_CalcATRSeries`, `V12_CalcDFSeries`, `V12_CalcPctRank`, `V12_Highest`, `V12_Lowest`). |
| [`V11_EA.mq5`](V11_EA.mq5) | Backtest-only H1 Expert Advisor (no live trading features, no Telegram, no kill switch). Runs closed-bar signal logic at each new H1 bar open, executes market entries at bar `t+1` open, dynamically updates moving targets (`lo_inner`/`up_inner` in Mode A; `mean_line` in Modes B & C), handles real-tick Mode B (`50%` partial close + BE) and Mode C (`BE` only) triggers, computes native `OrderCalcProfit` USD/CAD risk `R`, and exports full trade CSVs in `OnDeinit`. |
| [`V11_Debug.mq5`](V11_Debug.mq5) | Built-in unit tests (`RunV11UnitTests`) + per-bar CSV exporter (`time,open,high,low,close,mean_line,mean_range,lo_inner,up_inner,lo_outer,up_outer,atr,t_stat,df_hook,signal`), supporting both live chart history (`inp_use_csv_input=false`) and CSV OHLC input (`inp_use_csv_input=true`). |
| [`results/`](results/) | All 36 per-run trade-list CSVs (`V11_<SYMBOL>_<A|B|C>_<S1|S2>.csv`) plus [`summary.csv`](results/summary.csv). |

---

## 2. Exact Signal Parameters (`TVR_MASTER_ENGINE` Live Settings)

These override the defaults inside `TVR_V11_HOOK.pine` per the backtest brief:

| Parameter | Input Name | Value Used | Pine File Default |
| --- | --- | --- | --- |
| Lookback | `mrc_len` | **`200`** | `400` |
| Inner band (`× π`) | `mult_in` | `1.0` | `1.0` |
| Outer band (`× π`) | `mult_out` | **`2.415`** | `2.14` |
| Require outer band touch | `need_band` | **`true`** | `true` |
| Band touch window (bars) | `touch_win` | `3` | `3` |
| DF window | `df_len` | `100` | `100` |
| Flatness tolerance | `df_tol` | **`0.07`** | `0.05` |
| Percentile lookback | `norm_len` | `200` | `200` |
| Percentile cutoff (%) | `pct_cut` | `85.0` | `85.0` |
| ATR length (Wilder RMA) | `atr_len` | `14` | `14` |
| S1 initial stop (`× ATR`) | `sl_atr` | `1.5` | `1.5` |
| S2 initial stop extreme / buffer | `s2_bars` / `s2_buf` | `5` / `0.25` | — |
| Target | `exit_mode` | `A`: Inner band; `B`/`C`: Mean (`mean_line`) after BE at Inner band | `"Inner band"` |

---

## 3. How to Compile and Run

### Compilation
Copy [`../V12_Indicators.mqh`](../V12_Indicators.mqh) into both `<MT5_Data>\MQL5\Experts\` and `<MT5_Data>\MQL5\Scripts\`, and copy `V11\` into `<MT5_Data>\MQL5\Experts\V11\` and `<MT5_Data>\MQL5\Scripts\V11\`. Compile both files with `MetaEditor64.exe`:
- `V11_Debug.mq5`: **0 errors, 0 warnings**
- `V11_EA.mq5`: **0 errors, 0 warnings**

### Strategy Tester Setup (`V11_EA.mq5`)
- **Terminal / Server**: IC Markets Demo (`ICMarketsSC-Demo`, account `53148053`, hedging mode).
- **Timeframe & Model**: `H1`, Model `4` (`"Every tick based on real ticks"`), `Leverage = 1:500`, `Deposit = 10000`.
- **Per-Symbol Date Ranges, Lots, Commissions & Tick Coverage**:

| Symbol | Role | Test Period | Pre-Test Warmup Bars | Lot | Account Ccy | IC Raw Commission Applied | Real-Tick Archive Start |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `EURCHF` | Target cross | `2015.01.01`–`2026.11.27` | `6,149` (from 2014; history starts 2010) | `0.10` | `USD` | `$7.00 USD/lot` RT (`$0.70`/trade) | `2026.01.02` |
| `EURAUD` | Target cross | `2015.01.01`–`2026.11.27` | `6,132` (from 2014; history starts 2010) | `0.10` | `USD` | `$7.00 USD/lot` RT (`$0.70`/trade) | `2026.01.02` |
| `NZDCAD` | Target cross | `2015.01.01`–`2026.11.27` | `6,142` (from 2014; history starts 2010) | `0.10` | **`CAD`** | `CAD $9.50/lot` RT (`CAD $0.95`/trade) | `2026.04.01` |
| `CADCHF` | Target cross | `2025.07.01`–`2026.11.27` | `~3,100` (history starts `2025.01.02`) | `0.10` | `USD` | `$7.00 USD/lot` RT (`$0.70`/trade) | `2026.04.01` |
| `XAUUSD` | Control | `2018.01.01`–`2026.11.27` | `>3,500` (full H1 starts 2017) | `0.10` | `USD` | `$7.00 USD/lot` RT (`$0.70`/trade) | `2026.04.01` |
| `US30` | Control | `2018.01.01`–`2026.11.27` | `>3,500` (full H1 starts 2017) | `0.20` | `USD` | `$0.00` (indices commission-free) | `2026.01.02` |

**Important environment notes**:
1. **Commission**: `ICMarketsSC-Demo` (`53148053`) reports `DEAL_COMMISSION = 0.00` in Strategy Tester, so `extra_comm_per_lot_rt` deducts the standard IC Markets MT5 Raw Spread round-turn rate (`$7.00 USD/lot` on FX & XAUUSD, `CAD $9.50/lot` on CAD-denominated NZDCAD, `$0.00` on US30).
2. **`NZDCAD` Account Currency (`CAD`)**: `ICMarketsSC-Demo` only provides `USDCAD` history from `2025.01.02`, which caused MT5 Strategy Tester in `USD` mode to record `0.00` gross profit for 2015–2024 `NZDCAD` trades. Running `NZDCAD` with `Currency=CAD` evaluates `DEAL_PROFIT` and `OrderCalcProfit` natively across all 12 years (`2015–2026`) with zero conversion-pair dependency; dimensionless `R` is unaffected.
3. **`CADCHF` History Limit**: `ICMarketsSC-Demo` only carries `CADCHF` history from `2025.01.02` (`2025.hcc`, `2026.hcc`). Starting at `2025.07.01` preserves the required `>= 3,000` bar SuperSmoother warmup (`22–25` trades over ~17 months).
4. **`XAUUSD` & `US30` History Density**: `2012–2016` `.hcc` archives on `ICMarketsSC-Demo` contain only daily-granularity bars (`~258` bars/year); genuine H1/M1 history starts in early 2017, so tests run `2018.01.01`–`2026.11.27`.
5. **`US30` Lot Size (`0.20`)**: `US30` has `SYMBOL_VOLUME_MIN = 0.10` and `SYMBOL_VOLUME_STEP = 0.10`, so `0.10` lot cannot be split 50/50 in Mode B (`Half + BE`). `US30` runs use `fixed_lot = 0.20` (`0.10` + `0.10` split in Mode B); because `US30` has zero fixed commission, `R` metrics are invariant to lot size.
6. **Tick Synthesis Pre-2026**: Under `Model=4`, MT5 uses real ticks from `2026.01.02` / `2026.04.01` onward and M1-synthesized ticks prior to those dates.

### Parity Debug Script (`V11_Debug.mq5`)
- **Chart mode**: attach or run `V11\V11_Debug` on `EURCHF` H1 (`inp_use_csv_input=false`, `inp_start_date=2025.01.01 00:00`). Outputs `V11_Debug_Output.csv` to `MQL5\Files\` and `Common\Files\`.
- **CSV input mode (for TradingView comparison)**: place an OHLC CSV (`time,open,high,low,close,...`) in `Common\Files\V11_Input_OHLC.csv` and set `inp_use_csv_input=true` to verify exact 4+ sig-fig indicator and signal parity on identical bar data.

---

## 4. Parity Verification Results

1. **Unit Tests (`V11_Debug.mq5`)**:
   - `V11_Debug: ALL indicator & incremental unit tests PASSED.` (SuperSmoother constant/analytical checks, S1/S2 stop formulas, and 650-bar `V11_StepIncremental` vs `V11_ComputeAllSeries` equivalence `< 1e-11` with `0` direction mismatches).
2. **Independent Python Pine Reference Parity (`EURCHF` H1, `2025.01.02`–`2026.11.27`, `11,475` post-warmup bars via `inp_use_csv_input=true`)**:
   - `mean_line`: max abs diff `4.998e-09` (`max_rel = 5.480e-09`)
   - `mean_range`: max abs diff `4.999e-09` (`max_rel = 9.284e-06`)
   - `lo_inner` / `up_inner` / `lo_outer` / `up_outer`: max abs diff `5.000e-09` (`max_rel <= 5.541e-09`)
   - `atr`: max abs diff `4.999e-09` (`max_rel = 1.119e-05`)
   - `t_stat`: max abs diff `1.094e-08` (`max_rel = 5.275e-06`)
   - `df_hook` mismatches: **`0 / 11,475`** (`55` hooks)
   - `signal` mismatches: **`0 / 11,475`** (`21` signals)
3. **Same-Feed `V11_EA` (Mode A+S1) vs `V11_Debug` (`EURCHF` H1, `2025.01.01`–`2026.11.27`)**:
   - `18 / 21` (`85.7%`) exact bar + direction match; `0` logic mismatches.
   - The `3` feed-execution differences are: (`1`) `2025.02.12 00:01` SELL skipped because midnight rollover spread widened to `32.9` pips (`ask 0.94752 > sl 0.94751`); (`2`) `2025.03.05 21:00` SELL stopped at `00:07` on ask-spread widening, freeing the EA to take `2025.03.06 01:00` SELL which remained open across `2025.03.06 05:00`; (`3`) one signal shifted/blocked by prior trade duration.
4. **TradingView Parity Note**: `V11_Debug.mq5` (`inp_use_csv_input=true`) is ready to verify against a TradingView `EURCHF` H1 export (note: as established in V12, verify `:00` vs `:02` session bar alignment if any cross-feed timestamps differ).

---

## 5. Summary Results (All 36 Runs)

### EURCHF (`2015.01.01`–`2026.11.27`, `0.10` lot, USD)

| Mode | Trades | Win % | Avg R | PF | Total R | Max DD (R) | Max Loss Streak | Net (USD) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A+S1 (Inner / ATR) | 255 | 33.3% | -0.165 | 0.77 | -42.16 | 54.18 | 11 | -838.12 |
| A+S2 (Inner / Band) | 288 | 25.3% | -0.261 | 0.69 | -75.20 | 99.86 | 19 | -1,099.23 |
| B+S1 (Half+BE / ATR) | 255 | 32.9% | -0.154 | 0.78 | -39.38 | 54.38 | 11 | -745.03 |
| B+S2 (Half+BE / Band) | 288 | 25.0% | -0.255 | 0.70 | -73.49 | 100.81 | 19 | -1,058.93 |
| **C+S1 (BE only / ATR)** | **255** | **23.5%** | **-0.141** | **0.81** | **-36.07** | **54.81** | **19** | **-639.49** |
| C+S2 (BE only / Band) | 288 | 18.4% | -0.248 | 0.71 | -71.39 | 101.38 | 24 | -1,005.49 |

### EURAUD (`2015.01.01`–`2026.11.27`, `0.10` lot, USD)

| Mode | Trades | Win % | Avg R | PF | Total R | Max DD (R) | Max Loss Streak | Net (USD) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A+S1 (Inner / ATR) | 330 | 36.1% | -0.035 | 0.95 | -11.62 | 44.77 | 9 | -115.88 |
| A+S2 (Inner / Band) | 384 | 28.9% | -0.028 | 0.96 | -10.79 | 66.99 | 15 | +249.05 |
| B+S1 (Half+BE / ATR) | 330 | 36.1% | -0.002 | 1.00 | -0.74 | 42.19 | 9 | +245.12 |
| B+S2 (Half+BE / Band) | 384 | 28.9% | -0.000 | 1.00 | -0.19 | 66.04 | 15 | +609.33 |
| C+S1 (BE only / ATR) | 330 | 26.4% | +0.030 | 1.05 | +10.04 | 39.65 | 9 | +603.07 |
| **C+S2 (BE only / Band)** | **384** | **21.4%** | **+0.027** | **1.03** | **+10.28** | **67.17** | **17** | **+966.59** |

### CADCHF (`2025.07.01`–`2026.11.27`, `0.10` lot, USD — short broker history)

| Mode | Trades | Win % | Avg R | PF | Total R | Max DD (R) | Max Loss Streak | Net (USD) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A+S1 (Inner / ATR) | 22 | 40.9% | -0.018 | 0.97 | -0.40 | 6.39 | 5 | -7.18 |
| A+S2 (Inner / Band) | 25 | 28.0% | -0.305 | 0.63 | -7.63 | 8.33 | 6 | -24.30 |
| B+S1 (Half+BE / ATR) | 22 | 40.9% | +0.098 | 1.15 | +2.15 | 6.35 | 5 | +27.21 |
| B+S2 (Half+BE / Band) | 25 | 28.0% | -0.226 | 0.73 | -5.65 | 8.21 | 6 | +3.48 |
| **C+S1 (BE only / ATR)** | **22** | **36.4%** | **+0.212** | **1.32** | **+4.67** | **6.54** | **6** | **+61.12** |
| C+S2 (BE only / Band) | 25 | 24.0% | -0.148 | 0.82 | -3.71 | 8.25 | 7 | +30.78 |

### NZDCAD (`2015.01.01`–`2026.11.27`, `0.10` lot, CAD)

| Mode | Trades | Win % | Avg R | PF | Total R | Max DD (R) | Max Loss Streak | Net (CAD) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **A+S1 (Inner / ATR)** | **253** | **37.2%** | **-0.116** | **0.83** | **-29.33** | **47.83** | **13** | **-558.92** |
| A+S2 (Inner / Band) | 303 | 27.4% | -0.221 | 0.72 | -66.91 | 85.95 | 20 | -681.40 |
| B+S1 (Half+BE / ATR) | 253 | 37.2% | -0.142 | 0.79 | -35.80 | 52.14 | 13 | -698.65 |
| B+S2 (Half+BE / Band) | 303 | 27.4% | -0.251 | 0.68 | -76.20 | 92.88 | 20 | -846.21 |
| C+S1 (BE only / ATR) | 253 | 18.6% | -0.168 | 0.75 | -42.45 | 57.80 | 24 | -842.39 |
| C+S2 (BE only / Band) | 303 | 13.5% | -0.283 | 0.65 | -85.70 | 104.64 | 33 | -1,014.67 |

### XAUUSD (Control, `2018.01.01`–`2026.11.27`, `0.10` lot, USD)

| Mode | Trades | Win % | Avg R | PF | Total R | Max DD (R) | Max Loss Streak | Net (USD) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A+S1 (Inner / ATR) | 294 | 30.6% | -0.146 | 0.79 | -42.97 | 61.72 | 11 | -754.09 |
| A+S2 (Inner / Band) | 323 | 26.3% | -0.102 | 0.87 | -32.79 | 72.08 | 17 | +473.26 |
| B+S1 (Half+BE / ATR) | 294 | 30.6% | -0.121 | 0.83 | -35.64 | 55.39 | 11 | +1,089.03 |
| B+S2 (Half+BE / Band) | 323 | 26.3% | -0.121 | 0.84 | -39.19 | 68.32 | 17 | +1,272.68 |
| **C+S1 (BE only / ATR)** | **294** | **23.8%** | **-0.096** | **0.87** | **-28.21** | **49.64** | **17** | **+2,935.07** |
| C+S2 (BE only / Band) | 323 | 20.1% | -0.141 | 0.82 | -45.46 | 66.11 | 19 | +2,074.83 |

*(Note: on XAUUSD, net USD is positive in B/C despite negative Total R because secular gold price inflation from ~\$1,300 to ~\$4,000+ multiplied fixed 0.10-lot dollar risk in later years.)*

### US30 (Control, `2018.01.01`–`2026.11.27`, `0.20` lot, USD)

| Mode | Trades | Win % | Avg R | PF | Total R | Max DD (R) | Max Loss Streak | Net (USD) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A+S1 (Inner / ATR) | 253 | 34.4% | +0.042 | 1.06 | +10.75 | 12.03 | 11 | +884.41 |
| A+S2 (Inner / Band) | 292 | 25.7% | +0.036 | 1.05 | +10.41 | 21.35 | 13 | +512.39 |
| B+S1 (Half+BE / ATR) | 253 | 34.0% | +0.090 | 1.13 | +22.77 | 14.17 | 11 | +1,197.37 |
| B+S2 (Half+BE / Band) | 292 | 25.7% | +0.103 | 1.13 | +30.03 | 27.19 | 13 | +977.13 |
| C+S1 (BE only / ATR) | 253 | 25.3% | +0.137 | 1.20 | +34.79 | 18.07 | 14 | +1,510.28 |
| **C+S2 (BE only / Band)** | **292** | **19.5%** | **+0.170** | **1.22** | **+49.63** | **33.18** | **20** | **+1,441.52** |

---

## 6. Per-Year Breakdown (Best Mode per Symbol)

### EURCHF — C+S1 (BE only / ATR)

| Year | Trades | Win % | Total R | Max DD (R) |
| --- | ---: | ---: | ---: | ---: |
| 2015 | 13 | 30.8% | +7.13 | 3.17 |
| 2016 | 22 | 13.6% | -8.36 | 11.90 |
| 2017 | 19 | 36.8% | +2.42 | 6.35 |
| 2018 | 27 | 18.5% | -16.45 | 18.61 |
| 2019 | 31 | 32.3% | +6.70 | 7.95 |
| 2020 | 17 | 17.6% | -1.83 | 9.18 |
| 2021 | 24 | 12.5% | -16.34 | 18.57 |
| 2022 | 21 | 28.6% | +5.46 | 5.38 |
| 2023 | 32 | 18.8% | -12.33 | 12.33 |
| 2024 | 30 | 20.0% | -9.67 | 18.05 |
| 2025 | 8 | 37.5% | +4.02 | 5.49 |
| 2026 | 11 | 36.4% | +3.19 | 4.69 |

### EURAUD — C+S2 (BE only / Band)

| Year | Trades | Win % | Total R | Max DD (R) |
| --- | ---: | ---: | ---: | ---: |
| 2015 | 39 | 15.4% | -11.95 | 23.88 |
| 2016 | 23 | 13.0% | -6.72 | 13.53 |
| 2017 | 44 | 20.5% | -13.49 | 13.49 |
| 2018 | 39 | 5.1% | -25.67 | 27.75 |
| 2019 | 24 | 20.8% | +9.32 | 11.34 |
| 2020 | 45 | 15.6% | -7.10 | 17.14 |
| 2021 | 27 | 29.6% | +21.55 | 6.21 |
| 2022 | 35 | 25.7% | +4.46 | 11.39 |
| 2023 | 27 | 29.6% | +12.02 | 5.37 |
| 2024 | 24 | 37.5% | +10.72 | 7.88 |
| 2025 | 28 | 28.6% | +9.36 | 9.17 |
| 2026 | 29 | 27.6% | +7.78 | 5.70 |

### CADCHF — C+S1 (BE only / ATR)

| Year | Trades | Win % | Total R | Max DD (R) |
| --- | ---: | ---: | ---: | ---: |
| 2025 | 11 | 18.2% | -4.16 | 6.54 |
| 2026 | 11 | 54.5% | +8.84 | 2.18 |

### NZDCAD — A+S1 (Inner / ATR)

| Year | Trades | Win % | Total R | Max DD (R) |
| --- | ---: | ---: | ---: | ---: |
| 2015 | 16 | 56.2% | +4.75 | 3.84 |
| 2016 | 20 | 50.0% | +4.93 | 4.06 |
| 2017 | 25 | 40.0% | -0.44 | 6.35 |
| 2018 | 28 | 25.0% | -14.01 | 14.48 |
| 2019 | 17 | 35.3% | -3.10 | 6.77 |
| 2020 | 23 | 34.8% | -3.63 | 10.08 |
| 2021 | 28 | 35.7% | -0.85 | 9.12 |
| 2022 | 15 | 33.3% | -5.24 | 5.68 |
| 2023 | 18 | 33.3% | -1.39 | 8.06 |
| 2024 | 17 | 29.4% | -5.90 | 6.72 |
| 2025 | 19 | 42.1% | -1.06 | 8.30 |
| 2026 | 27 | 37.0% | -3.39 | 7.87 |

### XAUUSD — C+S1 (BE only / ATR)

| Year | Trades | Win % | Total R | Max DD (R) |
| --- | ---: | ---: | ---: | ---: |
| 2018 | 30 | 26.7% | -2.34 | 10.99 |
| 2019 | 46 | 13.0% | -26.13 | 26.13 |
| 2020 | 42 | 21.4% | -11.17 | 13.70 |
| 2021 | 27 | 22.2% | -2.42 | 7.15 |
| 2022 | 23 | 21.7% | -2.83 | 8.34 |
| 2023 | 22 | 40.9% | +9.05 | 6.26 |
| 2024 | 26 | 34.6% | +7.48 | 5.28 |
| 2025 | 36 | 22.2% | -0.72 | 9.45 |
| 2026 | 42 | 23.8% | +0.89 | 11.56 |

### US30 — C+S2 (BE only / Band)

| Year | Trades | Win % | Total R | Max DD (R) |
| --- | ---: | ---: | ---: | ---: |
| 2018 | 53 | 18.9% | +8.75 | 12.20 |
| 2019 | 22 | 27.3% | +9.69 | 11.63 |
| 2020 | 29 | 13.8% | -10.83 | 18.28 |
| 2021 | 24 | 33.3% | +31.76 | 5.30 |
| 2022 | 29 | 17.2% | -6.34 | 10.54 |
| 2023 | 38 | 10.5% | -18.92 | 18.92 |
| 2024 | 40 | 17.5% | -2.63 | 18.39 |
| 2025 | 34 | 32.4% | +37.71 | 5.04 |
| 2026 | 23 | 8.7% | +0.44 | 10.55 |

---

## 7. Slope & Beyond-Outer-Band Breakdown (Best Mode per Symbol)

### EURCHF — C+S1 (BE only / ATR)

| Filter | Bucket | Trades | Win % | Avg R | Total R |
| --- | --- | ---: | ---: | ---: | ---: |
| `\|slope_atr\|` | `< 0.5` | 28 | 17.9% | -0.481 | -13.46 |
| `\|slope_atr\|` | `0.5 - 1.0` | 64 | 28.1% | -0.045 | -2.88 |
| `\|slope_atr\|` | `1.0 - 2.0` | 114 | 23.7% | -0.117 | -13.36 |
| `\|slope_atr\|` | `> 2.0` | 49 | 20.4% | -0.130 | -6.36 |
| `beyond_outer` | `yes` | 212 | 22.6% | -0.178 | -37.83 |
| `beyond_outer` | `no` | 43 | 27.9% | +0.041 | +1.76 |

### EURAUD — C+S2 (BE only / Band)

| Filter | Bucket | Trades | Win % | Avg R | Total R |
| --- | --- | ---: | ---: | ---: | ---: |
| `\|slope_atr\|` | `< 0.5` | 46 | 15.2% | -0.279 | -12.84 |
| `\|slope_atr\|` | `0.5 - 1.0` | 80 | 17.5% | -0.149 | -11.88 |
| `\|slope_atr\|` | `1.0 - 2.0` | 167 | 26.3% | +0.290 | +48.43 |
| `\|slope_atr\|` | `> 2.0` | 91 | 18.7% | -0.147 | -13.42 |
| `beyond_outer` | `yes` | 302 | 22.2% | +0.064 | +19.48 |
| `beyond_outer` | `no` | 82 | 18.3% | -0.112 | -9.20 |

### CADCHF — C+S1 (BE only / ATR)

| Filter | Bucket | Trades | Win % | Avg R | Total R |
| --- | --- | ---: | ---: | ---: | ---: |
| `\|slope_atr\|` | `< 0.5` | 5 | 20.0% | -0.411 | -2.06 |
| `\|slope_atr\|` | `0.5 - 1.0` | 7 | 28.6% | -0.111 | -0.78 |
| `\|slope_atr\|` | `1.0 - 2.0` | 3 | 33.3% | -0.032 | -0.09 |
| `\|slope_atr\|` | `> 2.0` | 7 | 57.1% | +1.086 | +7.60 |
| `beyond_outer` | `yes` | 19 | 36.8% | +0.219 | +4.15 |
| `beyond_outer` | `no` | 3 | 33.3% | +0.174 | +0.52 |

### NZDCAD — A+S1 (Inner / ATR)

| Filter | Bucket | Trades | Win % | Avg R | Total R |
| --- | --- | ---: | ---: | ---: | ---: |
| `\|slope_atr\|` | `< 0.5` | 60 | 26.7% | -0.420 | -25.23 |
| `\|slope_atr\|` | `0.5 - 1.0` | 56 | 26.8% | -0.391 | -21.89 |
| `\|slope_atr\|` | `1.0 - 2.0` | 94 | 46.8% | +0.161 | +15.15 |
| `\|slope_atr\|` | `> 2.0` | 43 | 44.2% | +0.061 | +2.63 |
| `beyond_outer` | `yes` | 191 | 36.6% | -0.095 | -18.16 |
| `beyond_outer` | `no` | 62 | 38.7% | -0.180 | -11.17 |

### XAUUSD — C+S1 (BE only / ATR)

| Filter | Bucket | Trades | Win % | Avg R | Total R |
| --- | --- | ---: | ---: | ---: | ---: |
| `\|slope_atr\|` | `< 0.5` | 37 | 27.0% | -0.233 | -8.61 |
| `\|slope_atr\|` | `0.5 - 1.0` | 69 | 21.7% | -0.197 | -13.57 |
| `\|slope_atr\|` | `1.0 - 2.0` | 125 | 24.0% | -0.027 | -3.44 |
| `\|slope_atr\|` | `> 2.0` | 63 | 23.8% | -0.041 | -2.60 |
| `beyond_outer` | `yes` | 261 | 24.5% | -0.060 | -15.57 |
| `beyond_outer` | `no` | 33 | 18.2% | -0.383 | -12.64 |

### US30 — C+S2 (BE only / Band)

| Filter | Bucket | Trades | Win % | Avg R | Total R |
| --- | --- | ---: | ---: | ---: | ---: |
| `\|slope_atr\|` | `< 0.5` | 38 | 13.2% | -0.227 | -8.64 |
| `\|slope_atr\|` | `0.5 - 1.0` | 57 | 17.5% | -0.044 | -2.50 |
| `\|slope_atr\|` | `1.0 - 2.0` | 112 | 25.9% | +0.565 | +63.30 |
| `\|slope_atr\|` | `> 2.0` | 85 | 15.3% | -0.030 | -2.53 |
| `beyond_outer` | `yes` | 280 | 19.6% | +0.187 | +52.44 |
| `beyond_outer` | `no` | 12 | 16.7% | -0.234 | -2.81 |

---

## 8. Key Takeaways

1. **Inner-band exit (Mode A) loses money on slow FX crosses on H1**:
   - Under `Mode A` (exiting the full position at the inner band, Pine's baseline), **all 4 slow FX crosses are negative**: `EURCHF` (`-42.16 R` S1 / `-75.20 R` S2), `NZDCAD` (`-29.33 R` S1 / `-66.91 R` S2), `EURAUD` (`-11.62 R` S1 / `-10.79 R` S2), and `CADCHF` (`-0.40 R` S1 / `-7.63 R` S2 over its 17-month sample).
   - Win rates in `A+S1` (`33%–41%`) are not high enough to overcome `-1 R` stops plus spread/commission/swap when the target (`lo_inner`/`up_inner`) keeps drifting closer toward price on each bar.
2. **Moving SL to BE at the inner band and targeting `mean_line` (Mode C) consistently improves expectancy on 5 of 6 symbols**:
   - `EURAUD` flips from `-11.62 R` (`A+S1`) to `+10.04 R` (`C+S1`) / `+10.28 R` (`C+S2`), though its `2015–2020` period was heavily negative (`-55.61 R`) before turning consistently positive in `2021–2026` (`+65.89 R`).
   - `CADCHF` improves from `-0.40 R` to `+4.67 R` (`C+S1`), `EURCHF` improves from `-42.16 R` to `-36.07 R` (`C+S1`), and `XAUUSD` improves from `-42.97 R` to `-28.21 R` (`C+S1`). Only `NZDCAD` performs worse in `B`/`C` (`-35.80 R` / `-42.45 R` S1 vs `-29.33 R` in `A+S1`).
3. **Stop mode S1 (`1.5 × ATR`) beats S2 (`Beyond the band`) on slow FX crosses**:
   - S2 tightens initial stops on FX crosses, increasing trade churn and stopping out more often (`EURCHF` `288` vs `255` trades, `-75.20 R` vs `-42.16 R`; `NZDCAD` `303` vs `253` trades, `-66.91 R` vs `-29.33 R`).
4. **`US30` control outperformed all crosses**:
   - Contrary to the prior expectation that `US30` would be weaker, `US30` was positive in **all 6 modes**, scaling from `+10.75 R` (`A+S1`) to `+49.63 R` (`C+S2`, PF `1.22`), driven by fat-tailed mean reversions in `2021` (`+31.76 R`) and `2025` (`+37.71 R`) despite losing years in `2020`, `2022`, `2023`, and `2024`.
5. **Slope diagnostic**:
   - Low-slope entries (`|slope_atr| < 0.5`) lost money on **every single symbol** (`-2.06 R` to `-25.23 R`), whereas moderate-trend-extension entries (`|slope_atr| 1.0–2.0`) accounted for virtually all positive expectancy on `EURAUD` (`+48.43 R`), `NZDCAD` (`+15.15 R`), and `US30` (`+63.30 R`).
