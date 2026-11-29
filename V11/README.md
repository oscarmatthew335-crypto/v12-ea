# V11 Reversion Backtest EA (`TVR_V11_HOOK` MQL5 Port)

Backtest-only MetaTrader 5 Expert Advisor and verification suite for the **V11 reversion system** (`TVR_V11_HOOK.pine` with live `TVR_MASTER_ENGINE` settings), evaluated across 4 slow FX crosses (`EURCHF`, `EURAUD`, `CADCHF`, `NZDCAD`) and 2 controls (`XAUUSD`, `US30`) on **H1** over **IC Markets Demo** (`ICMarketsSC-Demo`), across all 72 combinations (`6 symbols × 3 exit modes × 2 stop modes × 2 lock states`).

---

## 1. Repository Files & Architecture

| File | Purpose |
| --- | --- |
| [`V11_Channel.mqh`](V11_Channel.mqh) | Pure Pine-equivalent SuperSmoother (`mean_line`, `mean_range`), inner/outer bands, outer-band touch window, S1/S2 stop logic, fast incremental O(1) bar-stepper (`V11_InitIncremental` / `V11_StepIncremental`), and Mode A+S1 bar simulator (`V11_SimStepBar`). Reuses `../V12_Indicators.mqh` (`V12_TrueRange`, `V12_CalcATRSeries`, `V12_CalcDFSeries`, `V12_CalcPctRank`, `V12_Highest`, `V12_Lowest`). |
| [`V11_EA.mq5`](V11_EA.mq5) | Backtest-only H1 Expert Advisor (no live trading features, no Telegram, no kill switch). Runs closed-bar signal logic at each new H1 bar open, executes market entries at bar `t+1` open, dynamically updates moving targets (`lo_inner`/`up_inner` in Mode A; `mean_line` in Modes B & C), handles real-tick Mode B (`50%` partial close + BE) and Mode C (`BE` only) triggers, implements directional `lock_after_loss` re-entry lock + `locked_signals` counter, computes native `OrderCalcProfit` risk `R`, and exports full trade CSVs in `OnDeinit`. |
| [`V11_Debug.mq5`](V11_Debug.mq5) | Built-in unit tests (`RunV11UnitTests`) + per-bar CSV exporter (`time,open,high,low,close,mean_line,mean_range,lo_inner,up_inner,lo_outer,up_outer,atr,t_stat,df_hook,signal`), supporting both live chart history (`inp_use_csv_input=false`) and CSV OHLC input (`inp_use_csv_input=true`). |
| [`results/`](results/) | All 72 per-run trade-list CSVs (`V11_<SYMBOL>_<A|B|C>_<S1|S2>.csv` for `lock_after_loss=false`, `V11_<SYMBOL>_<A|B|C>_<S1|S2>_LOCK.csv` for `lock_after_loss=true`) plus [`summary.csv`](results/summary.csv). |

---

## 2. Exact Signal Parameters & Re-Entry Lock Rule

### `TVR_MASTER_ENGINE` Live Settings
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

### Directional Re-Entry Lock (`lock_after_loss`, default `true`)
- **Arming**: When a trade closes at its initial stop (`exit_reason == "stop"`, full loss — NOT breakeven `BE` and NOT after an inner-band partial close), same-direction re-entry on that symbol is locked (`g_lock_long` or `g_lock_short`).
- **Unlocking**: The lock clears when any subsequent closed H1 bar touches `mean_line` (`low <= mean_line <= high`).
- **Opposite direction**: Entries in the opposite direction remain allowed at all times.
- **Logging**: Every valid entry signal skipped solely because of the active directional lock increments `locked_signals` (exported in the `.meta` sidecar and Tester log, and recorded for all 72 runs in [`summary.csv`](results/summary.csv)). `slope_atr` remains pure logged trade data, not a filter.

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
3. **`CADCHF` History Limit**: `ICMarketsSC-Demo` only carries `CADCHF` history from `2025.01.02` (`2025.hcc`, `2026.hcc`). Starting at `2025.07.01` preserves the required `>= 3,000` bar SuperSmoother warmup (`22–25` trades unlocked, `12` locked over ~17 months).
4. **`XAUUSD` & `US30` History Density**: `2012–2016` `.hcc` archives on `ICMarketsSC-Demo` contain only daily-granularity bars (`~258` bars/year); genuine H1/M1 history starts in early 2017, so tests run `2018.01.01`–`2026.11.27`.
5. **`US30` Lot Size (`0.20`)**: `US30` has `SYMBOL_VOLUME_MIN = 0.10` and `SYMBOL_VOLUME_STEP = 0.10`, so `0.10` lot cannot be split 50/50 in Mode B (`Half + BE`). `US30` runs use `fixed_lot = 0.20` (`0.10` + `0.10` split in Mode B); because `US30` has zero fixed commission, `R` metrics are invariant to lot size.
6. **Tick Synthesis Pre-2026**: Under `Model=4`, MT5 uses real ticks from `2026.01.02` / `2026.04.01` onward and M1-synthesized ticks prior to those dates.

### Parity Debug Script (`V11_Debug.mq5`)
- **Chart mode**: run `V11\V11_Debug` on `EURCHF` H1 (`inp_use_csv_input=false`, `inp_start_date=2025.01.01 00:00`). Outputs `V11_Debug_Output.csv` to `MQL5\Files\` and `Common\Files\`.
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
3. **Same-Feed `V11_EA` (`lock_after_loss=false`, Mode A+S1) vs `V11_Debug` (`EURCHF` H1, `2025.01.01`–`2026.11.27`)**:
   - `18 / 21` (`85.7%`) exact bar + direction match; `0` logic mismatches (3 differences from 32.9-pip midnight rollover spread and ask-spread stop cascade).
   - Regression check after adding `lock_after_loss`: `EURCHF A+S1` (`lock_after_loss=false`) matched the pre-lock CSV **255 / 255 rows identically**; with `lock_after_loss=true`, `EURCHF A+S1` produced `120` trades, `341` `locked_signals`, `41` immediate opposite-direction entries after stop losses, and `29` immediate same-direction entries after inner-band wins.
4. **TradingView Parity Note**: `V11_Debug.mq5` (`inp_use_csv_input=true`) is ready to verify against a TradingView `EURCHF` H1 export (checking `:00` vs `:02` session bar alignment if timestamps differ).

---

## 5. Summary Results (All 72 Runs: `lock_after_loss` OFF vs ON)

### EURCHF (`2015.01.01`–`2026.11.27`, `0.10` lot, USD)

| Mode | Lock | Trades | Locked Sigs | Win % | Avg R | PF | Total R | ΔR vs Off | Max DD (R) | Max Loss Streak | Net (USD) |
| --- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A+S1 (Inner / ATR) | OFF | 255 | 0 | 33.3% | -0.165 | 0.77 | -42.16 | — | 54.18 | 11 | -838.12 |
| A+S1 (Inner / ATR) | ON | 120 | 341 | 36.7% | -0.080 | 0.88 | -9.64 | +32.52 | 16.14 | 9 | -224.95 |
| A+S2 (Inner / Band) | OFF | 288 | 0 | 25.3% | -0.261 | 0.69 | -75.20 | — | 99.86 | 19 | -1,099.23 |
| A+S2 (Inner / Band) | ON | 119 | 370 | 29.4% | -0.222 | 0.73 | -26.36 | +48.84 | 32.54 | 9 | -462.27 |
| B+S1 (Half+BE / ATR) | OFF | 255 | 0 | 32.9% | -0.154 | 0.78 | -39.38 | — | 54.38 | 11 | -745.03 |
| B+S1 (Half+BE / ATR) | ON | 120 | 341 | 35.8% | -0.030 | 0.96 | -3.58 | +35.80 | 13.25 | 9 | -70.87 |
| B+S2 (Half+BE / Band) | OFF | 288 | 0 | 25.0% | -0.255 | 0.70 | -73.49 | — | 100.81 | 19 | -1,058.93 |
| B+S2 (Half+BE / Band) | ON | 119 | 370 | 28.6% | -0.159 | 0.80 | -18.92 | +54.57 | 26.86 | 9 | -354.31 |
| C+S1 (BE only / ATR) | OFF | 255 | 0 | 23.5% | -0.141 | 0.81 | -36.07 | — | 54.81 | 19 | -639.49 |
| **C+S1 (BE only / ATR)** | **ON** | **120** | **341** | **26.7%** | **+0.026** | **1.04** | **+3.11** | **+39.17** | **16.13** | **11** | **+97.37** |
| C+S2 (BE only / Band) | OFF | 288 | 0 | 18.4% | -0.248 | 0.71 | -71.39 | — | 101.38 | 24 | -1,005.49 |
| C+S2 (BE only / Band) | ON | 119 | 370 | 22.7% | -0.092 | 0.89 | -11.00 | +60.39 | 23.31 | 11 | -231.76 |

### EURAUD (`2015.01.01`–`2026.11.27`, `0.10` lot, USD)

| Mode | Lock | Trades | Locked Sigs | Win % | Avg R | PF | Total R | ΔR vs Off | Max DD (R) | Max Loss Streak | Net (USD) |
| --- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A+S1 (Inner / ATR) | OFF | 330 | 0 | 36.1% | -0.035 | 0.95 | -11.62 | — | 44.77 | 9 | -115.88 |
| A+S1 (Inner / ATR) | ON | 160 | 450 | 36.2% | -0.076 | 0.89 | -12.12 | -0.49 | 27.26 | 10 | -242.00 |
| A+S2 (Inner / Band) | OFF | 384 | 0 | 28.9% | -0.028 | 0.96 | -10.79 | — | 66.99 | 15 | +249.05 |
| A+S2 (Inner / Band) | ON | 159 | 503 | 29.6% | -0.065 | 0.92 | -10.34 | +0.45 | 35.41 | 12 | +133.07 |
| B+S1 (Half+BE / ATR) | OFF | 330 | 0 | 36.1% | -0.002 | 1.00 | -0.74 | — | 42.19 | 9 | +245.12 |
| B+S1 (Half+BE / ATR) | ON | 160 | 450 | 36.2% | -0.056 | 0.92 | -8.99 | -8.24 | 24.96 | 10 | -79.43 |
| B+S2 (Half+BE / Band) | OFF | 384 | 0 | 28.9% | -0.000 | 1.00 | -0.19 | — | 66.04 | 15 | +609.33 |
| B+S2 (Half+BE / Band) | ON | 159 | 503 | 29.6% | -0.016 | 0.98 | -2.53 | -2.34 | 32.83 | 12 | +380.37 |
| C+S1 (BE only / ATR) | OFF | 330 | 0 | 26.4% | +0.030 | 1.05 | +10.04 | — | 39.65 | 9 | +603.07 |
| C+S1 (BE only / ATR) | ON | 160 | 450 | 24.4% | -0.037 | 0.95 | -5.91 | -15.94 | 23.45 | 19 | +81.70 |
| **C+S2 (BE only / Band)** | **OFF** | **384** | **0** | **21.4%** | **+0.027** | **1.03** | **+10.28** | **—** | **67.17** | **17** | **+966.59** |
| C+S2 (BE only / Band) | ON | 159 | 503 | 21.4% | +0.033 | 1.04 | +5.21 | -5.07 | 30.93 | 19 | +626.37 |

### CADCHF (`2025.07.01`–`2026.11.27`, `0.10` lot, USD — short broker history)

| Mode | Lock | Trades | Locked Sigs | Win % | Avg R | PF | Total R | ΔR vs Off | Max DD (R) | Max Loss Streak | Net (USD) |
| --- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A+S1 (Inner / ATR) | OFF | 22 | 0 | 40.9% | -0.018 | 0.97 | -0.40 | — | 6.39 | 5 | -7.18 |
| A+S1 (Inner / ATR) | ON | 12 | 31 | 33.3% | -0.296 | 0.61 | -3.56 | -3.16 | 5.46 | 3 | -61.55 |
| A+S2 (Inner / Band) | OFF | 25 | 0 | 28.0% | -0.305 | 0.63 | -7.63 | — | 8.33 | 6 | -24.30 |
| A+S2 (Inner / Band) | ON | 12 | 40 | 16.7% | -0.596 | 0.41 | -7.15 | +0.48 | 7.15 | 5 | -48.73 |
| B+S1 (Half+BE / ATR) | OFF | 22 | 0 | 40.9% | +0.098 | 1.15 | +2.15 | — | 6.35 | 5 | +27.21 |
| B+S1 (Half+BE / ATR) | ON | 12 | 31 | 33.3% | -0.287 | 0.62 | -3.45 | -5.60 | 5.96 | 3 | -63.55 |
| B+S2 (Half+BE / Band) | OFF | 25 | 0 | 28.0% | -0.226 | 0.73 | -5.65 | — | 8.21 | 6 | +3.48 |
| B+S2 (Half+BE / Band) | ON | 12 | 40 | 16.7% | -0.655 | 0.35 | -7.86 | -2.21 | 7.86 | 5 | -57.34 |
| **C+S1 (BE only / ATR)** | **OFF** | **22** | **0** | **36.4%** | **+0.212** | **1.32** | **+4.67** | **—** | **6.54** | **6** | **+61.12** |
| C+S1 (BE only / ATR) | ON | 12 | 31 | 25.0% | -0.279 | 0.64 | -3.35 | -8.02 | 6.50 | 6 | -65.67 |
| C+S2 (BE only / Band) | OFF | 25 | 0 | 24.0% | -0.148 | 0.82 | -3.71 | — | 8.25 | 7 | +30.78 |
| C+S2 (BE only / Band) | ON | 12 | 40 | 8.3% | -0.715 | 0.30 | -8.58 | -4.87 | 8.58 | 6 | -66.07 |

### NZDCAD (`2015.01.01`–`2026.11.27`, `0.10` lot, CAD)

| Mode | Lock | Trades | Locked Sigs | Win % | Avg R | PF | Total R | ΔR vs Off | Max DD (R) | Max Loss Streak | Net (CAD) |
| --- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A+S1 (Inner / ATR) | OFF | 253 | 0 | 37.2% | -0.116 | 0.83 | -29.33 | — | 47.83 | 13 | -558.92 |
| **A+S1 (Inner / ATR)** | **ON** | **139** | **329** | **34.5%** | **-0.167** | **0.76** | **-23.19** | **+6.14** | **39.55** | **9** | **-331.58** |
| A+S2 (Inner / Band) | OFF | 303 | 0 | 27.4% | -0.221 | 0.72 | -66.91 | — | 85.95 | 20 | -681.40 |
| A+S2 (Inner / Band) | ON | 138 | 412 | 23.2% | -0.235 | 0.72 | -32.43 | +34.48 | 54.51 | 22 | -236.50 |
| B+S1 (Half+BE / ATR) | OFF | 253 | 0 | 37.2% | -0.142 | 0.79 | -35.80 | — | 52.14 | 13 | -698.65 |
| B+S1 (Half+BE / ATR) | ON | 139 | 329 | 34.5% | -0.231 | 0.67 | -32.12 | +3.68 | 44.33 | 9 | -493.12 |
| B+S2 (Half+BE / Band) | OFF | 303 | 0 | 27.4% | -0.251 | 0.68 | -76.20 | — | 92.88 | 20 | -846.21 |
| B+S2 (Half+BE / Band) | ON | 138 | 412 | 23.2% | -0.255 | 0.70 | -35.18 | +41.02 | 54.49 | 22 | -269.62 |
| C+S1 (BE only / ATR) | OFF | 253 | 0 | 18.6% | -0.168 | 0.75 | -42.45 | — | 57.80 | 24 | -842.39 |
| C+S1 (BE only / ATR) | ON | 139 | 329 | 14.4% | -0.296 | 0.59 | -41.16 | +1.29 | 52.04 | 29 | -657.06 |
| C+S2 (BE only / Band) | OFF | 303 | 0 | 13.5% | -0.283 | 0.65 | -85.70 | — | 104.64 | 33 | -1,014.67 |
| C+S2 (BE only / Band) | ON | 138 | 412 | 12.3% | -0.276 | 0.68 | -38.05 | +47.65 | 55.59 | 29 | -304.78 |

### XAUUSD (Control, `2018.01.01`–`2026.11.27`, `0.10` lot, USD)

| Mode | Lock | Trades | Locked Sigs | Win % | Avg R | PF | Total R | ΔR vs Off | Max DD (R) | Max Loss Streak | Net (USD) |
| --- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A+S1 (Inner / ATR) | OFF | 294 | 0 | 30.6% | -0.146 | 0.79 | -42.97 | — | 61.72 | 11 | -754.09 |
| A+S1 (Inner / ATR) | ON | 139 | 424 | 33.1% | -0.116 | 0.83 | -16.14 | +26.82 | 32.70 | 9 | -462.61 |
| A+S2 (Inner / Band) | OFF | 323 | 0 | 26.3% | -0.102 | 0.87 | -32.79 | — | 72.08 | 17 | +473.26 |
| A+S2 (Inner / Band) | ON | 139 | 459 | 26.6% | -0.091 | 0.88 | -12.69 | +20.10 | 35.96 | 9 | -966.99 |
| B+S1 (Half+BE / ATR) | OFF | 294 | 0 | 30.6% | -0.121 | 0.83 | -35.64 | — | 55.39 | 11 | +1,089.03 |
| B+S1 (Half+BE / ATR) | ON | 139 | 424 | 33.1% | -0.060 | 0.91 | -8.40 | +27.24 | 27.86 | 9 | +638.83 |
| B+S2 (Half+BE / Band) | OFF | 323 | 0 | 26.3% | -0.121 | 0.84 | -39.19 | — | 68.32 | 17 | +1,272.68 |
| B+S2 (Half+BE / Band) | ON | 139 | 459 | 26.6% | -0.101 | 0.87 | -14.07 | +25.12 | 33.83 | 9 | -921.99 |
| C+S1 (BE only / ATR) | OFF | 294 | 0 | 23.8% | -0.096 | 0.87 | -28.21 | — | 49.64 | 17 | +2,935.07 |
| **C+S1 (BE only / ATR)** | **ON** | **139** | **424** | **25.9%** | **-0.004** | **0.99** | **-0.53** | **+27.68** | **24.31** | **14** | **+1,745.62** |
| C+S2 (BE only / Band) | OFF | 323 | 0 | 20.1% | -0.141 | 0.82 | -45.46 | — | 66.11 | 19 | +2,074.83 |
| C+S2 (BE only / Band) | ON | 139 | 459 | 20.1% | -0.110 | 0.86 | -15.29 | +30.17 | 32.36 | 14 | -872.42 |

### US30 (Control, `2018.01.01`–`2026.11.27`, `0.20` lot, USD)

| Mode | Lock | Trades | Locked Sigs | Win % | Avg R | PF | Total R | ΔR vs Off | Max DD (R) | Max Loss Streak | Net (USD) |
| --- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A+S1 (Inner / ATR) | OFF | 253 | 0 | 34.4% | +0.042 | 1.06 | +10.75 | — | 12.03 | 11 | +884.41 |
| A+S1 (Inner / ATR) | ON | 129 | 401 | 33.3% | -0.083 | 0.88 | -10.66 | -21.40 | 17.55 | 10 | -63.94 |
| A+S2 (Inner / Band) | OFF | 292 | 0 | 25.7% | +0.036 | 1.05 | +10.41 | — | 21.35 | 13 | +512.39 |
| A+S2 (Inner / Band) | ON | 129 | 447 | 24.8% | -0.073 | 0.91 | -9.35 | -19.77 | 17.27 | 10 | -371.16 |
| B+S1 (Half+BE / ATR) | OFF | 253 | 0 | 34.0% | +0.090 | 1.13 | +22.77 | — | 14.17 | 11 | +1,197.37 |
| B+S1 (Half+BE / ATR) | ON | 129 | 401 | 33.3% | -0.028 | 0.96 | -3.58 | -26.35 | 16.62 | 10 | +174.78 |
| B+S2 (Half+BE / Band) | OFF | 292 | 0 | 25.7% | +0.103 | 1.13 | +30.03 | — | 27.19 | 13 | +977.13 |
| B+S2 (Half+BE / Band) | ON | 129 | 447 | 24.8% | -0.024 | 0.97 | -3.12 | -33.15 | 19.10 | 10 | -257.26 |
| C+S1 (BE only / ATR) | OFF | 253 | 0 | 25.3% | +0.137 | 1.20 | +34.79 | — | 18.07 | 14 | +1,510.28 |
| C+S1 (BE only / ATR) | ON | 129 | 401 | 24.8% | +0.027 | 1.04 | +3.49 | -31.29 | 16.45 | 12 | +413.33 |
| **C+S2 (BE only / Band)** | **OFF** | **292** | **0** | **19.5%** | **+0.170** | **1.22** | **+49.63** | **—** | **33.18** | **20** | **+1,441.52** |
| C+S2 (BE only / Band) | ON | 129 | 447 | 18.6% | +0.024 | 1.03 | +3.10 | -46.53 | 25.08 | 13 | -143.50 |

---

## 6. Per-Year Breakdown (Best Mode Overall per Symbol)

### EURCHF — C+S1 (BE only / ATR) [Lock=ON]

| Year | Trades | Win % | Total R | Max DD (R) |
| --- | ---: | ---: | ---: | ---: |
| 2015 | 9 | 33.3% | +5.67 | 2.02 |
| 2016 | 11 | 9.1% | -5.76 | 6.95 |
| 2017 | 12 | 33.3% | +1.47 | 3.61 |
| 2018 | 8 | 25.0% | -1.49 | 3.09 |
| 2019 | 15 | 20.0% | -4.87 | 8.55 |
| 2020 | 8 | 25.0% | +1.12 | 4.45 |
| 2021 | 6 | 16.7% | -2.20 | 4.30 |
| 2022 | 13 | 30.8% | +4.59 | 3.15 |
| 2023 | 12 | 33.3% | +1.32 | 3.19 |
| 2024 | 13 | 23.1% | -3.34 | 9.38 |
| 2025 | 5 | 40.0% | +4.50 | 3.21 |
| 2026 | 8 | 37.5% | +2.09 | 2.66 |

### EURAUD — C+S2 (BE only / Band) [Lock=OFF]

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

### CADCHF — C+S1 (BE only / ATR) [Lock=OFF]

| Year | Trades | Win % | Total R | Max DD (R) |
| --- | ---: | ---: | ---: | ---: |
| 2025 | 11 | 18.2% | -4.16 | 6.54 |
| 2026 | 11 | 54.5% | +8.84 | 2.18 |

### NZDCAD — A+S1 (Inner / ATR) [Lock=ON]

| Year | Trades | Win % | Total R | Max DD (R) |
| --- | ---: | ---: | ---: | ---: |
| 2015 | 10 | 60.0% | +2.38 | 3.10 |
| 2016 | 14 | 57.1% | +7.22 | 2.07 |
| 2017 | 12 | 25.0% | -4.90 | 6.27 |
| 2018 | 14 | 14.3% | -11.22 | 11.22 |
| 2019 | 10 | 30.0% | -3.78 | 5.44 |
| 2020 | 11 | 36.4% | -1.24 | 5.23 |
| 2021 | 15 | 33.3% | -1.07 | 5.28 |
| 2022 | 9 | 22.2% | -4.97 | 5.28 |
| 2023 | 11 | 36.4% | +1.47 | 5.21 |
| 2024 | 12 | 16.7% | -8.29 | 8.29 |
| 2025 | 9 | 44.4% | +0.56 | 4.18 |
| 2026 | 12 | 41.7% | +0.66 | 3.22 |

### XAUUSD — C+S1 (BE only / ATR) [Lock=ON]

| Year | Trades | Win % | Total R | Max DD (R) |
| --- | ---: | ---: | ---: | ---: |
| 2018 | 16 | 18.8% | -2.68 | 5.35 |
| 2019 | 16 | 18.8% | -7.22 | 8.67 |
| 2020 | 14 | 28.6% | -0.48 | 6.03 |
| 2021 | 16 | 18.8% | -4.51 | 5.32 |
| 2022 | 12 | 16.7% | -7.35 | 7.38 |
| 2023 | 13 | 46.2% | +10.60 | 3.34 |
| 2024 | 19 | 36.8% | +7.65 | 3.21 |
| 2025 | 16 | 18.8% | +1.20 | 7.00 |
| 2026 | 17 | 29.4% | +2.27 | 4.06 |

### US30 — C+S2 (BE only / Band) [Lock=OFF]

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

## 7. Slope & Beyond-Outer-Band Breakdown (Best Mode Overall per Symbol)

### EURCHF — C+S1 (BE only / ATR) [Lock=ON]

| Filter | Bucket | Trades | Win % | Avg R | Total R |
| --- | --- | ---: | ---: | ---: | ---: |
| `\|slope_atr\|` | `< 0.5` | 25 | 20.0% | -0.357 | -8.93 |
| `\|slope_atr\|` | `0.5 - 1.0` | 42 | 33.3% | +0.279 | +11.72 |
| `\|slope_atr\|` | `1.0 - 2.0` | 49 | 24.5% | +0.004 | +0.20 |
| `\|slope_atr\|` | `> 2.0` | 4 | 25.0% | +0.028 | +0.11 |
| `beyond_outer` | `yes` | 83 | 25.3% | -0.014 | -1.13 |
| `beyond_outer` | `no` | 37 | 29.7% | +0.114 | +4.23 |

### EURAUD — C+S2 (BE only / Band) [Lock=OFF]

| Filter | Bucket | Trades | Win % | Avg R | Total R |
| --- | --- | ---: | ---: | ---: | ---: |
| `\|slope_atr\|` | `< 0.5` | 46 | 15.2% | -0.279 | -12.84 |
| `\|slope_atr\|` | `0.5 - 1.0` | 80 | 17.5% | -0.149 | -11.88 |
| `\|slope_atr\|` | `1.0 - 2.0` | 167 | 26.3% | +0.290 | +48.43 |
| `\|slope_atr\|` | `> 2.0` | 91 | 18.7% | -0.147 | -13.42 |
| `beyond_outer` | `yes` | 302 | 22.2% | +0.064 | +19.48 |
| `beyond_outer` | `no` | 82 | 18.3% | -0.112 | -9.20 |

### CADCHF — C+S1 (BE only / ATR) [Lock=OFF]

| Filter | Bucket | Trades | Win % | Avg R | Total R |
| --- | --- | ---: | ---: | ---: | ---: |
| `\|slope_atr\|` | `< 0.5` | 5 | 20.0% | -0.411 | -2.06 |
| `\|slope_atr\|` | `0.5 - 1.0` | 7 | 28.6% | -0.111 | -0.78 |
| `\|slope_atr\|` | `1.0 - 2.0` | 3 | 33.3% | -0.032 | -0.09 |
| `\|slope_atr\|` | `> 2.0` | 7 | 57.1% | +1.086 | +7.60 |
| `beyond_outer` | `yes` | 19 | 36.8% | +0.219 | +4.15 |
| `beyond_outer` | `no` | 3 | 33.3% | +0.174 | +0.52 |

### NZDCAD — A+S1 (Inner / ATR) [Lock=ON]

| Filter | Bucket | Trades | Win % | Avg R | Total R |
| --- | --- | ---: | ---: | ---: | ---: |
| `\|slope_atr\|` | `< 0.5` | 52 | 26.9% | -0.434 | -22.55 |
| `\|slope_atr\|` | `0.5 - 1.0` | 35 | 34.3% | -0.171 | -6.00 |
| `\|slope_atr\|` | `1.0 - 2.0` | 46 | 45.7% | +0.197 | +9.05 |
| `\|slope_atr\|` | `> 2.0` | 6 | 16.7% | -0.615 | -3.69 |
| `beyond_outer` | `yes` | 99 | 34.3% | -0.129 | -12.75 |
| `beyond_outer` | `no` | 40 | 35.0% | -0.261 | -10.44 |

### XAUUSD — C+S1 (BE only / ATR) [Lock=ON]

| Filter | Bucket | Trades | Win % | Avg R | Total R |
| --- | --- | ---: | ---: | ---: | ---: |
| `\|slope_atr\|` | `< 0.5` | 27 | 22.2% | -0.390 | -10.53 |
| `\|slope_atr\|` | `0.5 - 1.0` | 48 | 20.8% | -0.201 | -9.64 |
| `\|slope_atr\|` | `1.0 - 2.0` | 56 | 32.1% | +0.319 | +17.87 |
| `\|slope_atr\|` | `> 2.0` | 8 | 25.0% | +0.220 | +1.76 |
| `beyond_outer` | `yes` | 119 | 26.9% | +0.019 | +2.25 |
| `beyond_outer` | `no` | 20 | 20.0% | -0.139 | -2.78 |

### US30 — C+S2 (BE only / Band) [Lock=OFF]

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

1. **Inner-band exit (Mode A) loses money on slow FX crosses — both with and without the re-entry lock**:
   - Without lock (`OFF`), Mode A loses across all 4 crosses (`EURCHF -42.16 R`, `NZDCAD -29.33 R`, `EURAUD -11.62 R`, `CADCHF -0.40 R`).
   - With `lock_after_loss=true` (`ON`), Mode A still loses across all 4 crosses (`EURCHF -9.64 R`, `EURAUD -12.12 R`, `NZDCAD -23.19 R`, `CADCHF -3.56 R`).
2. **What `lock_after_loss` saved vs. what it cost**:
   - **Massive drawdown & loss reduction on grinding/trending crosses and Gold**:
     - `EURCHF`: improved every mode by **`+32.52 R` to `+60.39 R`** (`341–370` signals locked), cutting `Max DD` by more than half (`54–101 R` -> `13–33 R`) and flipping `C+S1` from `-36.07 R` to **`+3.11 R`**.
     - `NZDCAD`: improved every mode by **`+1.29 R` to `+47.65 R`** (`329–412` signals locked), cutting `Max DD` nearly in half on S2 (`86–105 R` -> `54–56 R`), though all modes remain negative (`-23.19 R` best).
     - `XAUUSD`: improved every mode by **`+20.10 R` to `+30.17 R`** (`424–459` signals locked), bringing `C+S1` from `-28.21 R` to breakeven (**`-0.53 R`**, `+$1,745.62 USD`).
   - **Substantial opportunity cost on snapping-back instruments (`US30`, `EURAUD`, `CADCHF`)**:
     - `US30`: `401–447` locked signals cost **`-19.77 R` to `-46.53 R`** (`C+S2` fell from **`+49.63 R`** to `+3.10 R`; `A+S1` fell from `+10.75 R` to `-10.66 R`). On `US30`, the second/third attempt after an initial stop is where the sharp mean-reversion spike occurs.
     - `EURAUD`: `450–503` locked signals reduced `C+S1` (`+10.04 R` -> `-5.91 R`) and `C+S2` (`+10.28 R` -> `+5.21 R`), though `Max DD` fell (`67.17 R` -> `30.93 R`).
     - `CADCHF` (17-month sample): `31–40` locked signals turned `B+S1` (`+2.15 R` -> `-3.45 R`) and `C+S1` (`+4.67 R` -> `-3.35 R`) negative.
3. **Mode C (`BE only` -> `mean_line`) + S1 vs S2**:
   - Moving SL to breakeven at the inner band and riding to `mean_line` (`Mode C`) remains the strongest exit structure across 5 of 6 symbols (except `NZDCAD`, where `A+S1` loses least).
   - `S1` (`1.5 × ATR`) remains superior to `S2` (`Beyond the band`) on `EURCHF`, `CADCHF`, `NZDCAD`, and `XAUUSD`; `S2` only wins on `EURAUD` (`C+S2`) and `US30` (`C+S2` unlocked).
4. **Slope diagnostic (logged, not filtered)**:
   - Flat-slope entries (`|slope_atr| < 0.5`) lost money in the best mode of **all 6 symbols** (`-2.06 R` to `-22.55 R`). Positive expectancy concentrates in `|slope_atr| 0.5–2.0` (`EURCHF` `0.5–1.0` `+11.72 R`; `EURAUD` `1.0–2.0` `+48.43 R`; `NZDCAD` `1.0–2.0` `+9.05 R`; `XAUUSD` `1.0–2.0` `+17.87 R`; `US30` `1.0–2.0` `+63.30 R`).
