//+------------------------------------------------------------------+
//|                                                    V11_Debug.mq5 |
//|     Per-bar indicator/signal CSV exporter & unit-test script     |
//+------------------------------------------------------------------+
#property copyright "V11 Backtest"
#property version   "1.00"
#property script_show_inputs
#property strict

#include "../V12_Indicators.mqh"
#include "V11_Channel.mqh"

//+------------------------------------------------------------------+
//| Script Inputs (live TVR_MASTER_ENGINE defaults)                  |
//+------------------------------------------------------------------+
input group "Debug Output & Mode"
input datetime      inp_start_date      = D'2025.01.01 00:00';     // Start date for CSV rows
input bool          inp_use_csv_input   = false;                   // Read OHLC from CSV instead of chart
input string        inp_input_csv_name  = "V11_Input_OHLC.csv";    // Input OHLC CSV (MQL5\Files or Common\Files)
input string        inp_output_csv_name = "V11_Debug_Output.csv";  // Output CSV file name
input bool          inp_run_unit_tests  = true;                    // Run pure-function unit tests
input int           inp_warmup_bars     = 3200;                    // Extra closed bars before start_date

input group "TVR V11 Channel & Trigger (live TVR_MASTER_ENGINE settings)"
input int           mrc_len   = 200;    // Lookback
input double        mult_in   = 1.0;    // Inner band (x pi)
input double        mult_out  = 2.415;  // Outer band (x pi)
input bool          need_band = true;   // Require an outer band touch
input int           touch_win = 3;      // Band touch within (bars) of the hook

input group "DF Gauge & Exit"
input int           df_len    = 100;    // DF window
input double        df_tol    = 0.07;   // Flatness tolerance
input int           norm_len  = 200;    // Percentile lookback
input double        pct_cut   = 85.0;   // Percentile cutoff (%)
input int           atr_len   = 14;     // ATR length
input double        sl_atr    = 1.5;    // Stop (x ATR)

//+------------------------------------------------------------------+
//| Assertion helpers for unit tests                                 |
//+------------------------------------------------------------------+
bool AssertNear(const string name, double actual, double expected, double tol)
{
   double diff = MathAbs(actual - expected);
   if(diff > tol || !MathIsValidNumber(actual))
   {
      PrintFormat("V11 UNIT TEST FAIL [%s]: actual=%.12f expected=%.12f diff=%.12f (tol=%.12f)",
                  name, actual, expected, diff, tol);
      return false;
   }
   return true;
}

bool AssertBool(const string name, bool actual, bool expected)
{
   if(actual != expected)
   {
      PrintFormat("V11 UNIT TEST FAIL [%s]: actual=%s expected=%s",
                  name, (actual ? "true" : "false"), (expected ? "true" : "false"));
      return false;
   }
   return true;
}

bool AssertInt(const string name, int actual, int expected)
{
   if(actual != expected)
   {
      PrintFormat("V11 UNIT TEST FAIL [%s]: actual=%d expected=%d",
                  name, actual, expected);
      return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Self-contained unit tests on V11_Channel.mqh pure functions      |
//+------------------------------------------------------------------+
bool RunV11UnitTests()
{
   bool all_ok = true;

   // 1. SuperSmoother constant series test: ss == K after seed
   double c_const[10];
   for(int i = 0; i < 10; i++) c_const[i] = 1.25;
   double ss_const[];
   all_ok &= AssertBool("SS constant ok", V11_CalcSuperSmootherSeries(c_const, 10, 200, ss_const), true);
   all_ok &= AssertNear("SS bar0 na", ss_const[9], EMPTY_VALUE, 1e-12);
   all_ok &= AssertNear("SS bar1 na", ss_const[8], EMPTY_VALUE, 1e-12);
   all_ok &= AssertNear("SS bar2 const", ss_const[7], 1.25, 1e-12);
   all_ok &= AssertNear("SS bar9 const", ss_const[0], 1.25, 1e-12);

   // 2. SuperSmoother analytical 5-bar test (len=10, series order [0]=newest .. [4]=oldest)
   double src5[5] = { 104.0, 103.0, 102.0, 101.0, 100.0 };
   double ss5[];
   double c1, c2, c3;
   V11_SuperSmootherCoeffs(10, c1, c2, c3);
   all_ok &= AssertBool("SS 5-bar ok", V11_CalcSuperSmootherSeries(src5, 5, 10, ss5), true);
   double exp2 = c1 * 102.0 + c2 * 101.0 + c3 * 100.0; // idx=2 (bar 2: ss[1]=na->101, ss[2]=na->100)
   double exp1 = c1 * 103.0 + c2 * exp2  + c3 * 101.0; // idx=1 (bar 3: ss[1]=exp2, ss[2]=na->src[3]=101)
   double exp0 = c1 * 104.0 + c2 * exp1  + c3 * exp2;  // idx=0 (bar 4: ss[1]=exp1, ss[2]=exp2)
   all_ok &= AssertNear("SS analytical idx2", ss5[2], exp2, 1e-12);
   all_ok &= AssertNear("SS analytical idx1", ss5[1], exp1, 1e-12);
   all_ok &= AssertNear("SS analytical idx0", ss5[0], exp0, 1e-12);

   // 3. Initial stop S1 and S2 checks (series order [0]=newest)
   V11_Params p;
   p.SetDefaults();
   double h_st[6] = { 1.12, 1.13, 1.15, 1.14, 1.11, 1.10 };
   double l_st[6] = { 1.07, 1.06, 1.08, 1.09, 1.08, 1.09 };
   double c_st[6] = { 1.08, 1.09, 1.10, 1.11, 1.10, 1.095 };
   double atr_v = 0.02, lo_out = 1.075, up_out = 1.145;
   p.stop_mode = STOP_ATR;
   all_ok &= AssertNear("S1 Long SL",  V11_CalcInitialStop( 1, 0, h_st, l_st, c_st, atr_v, lo_out, up_out, p), 1.08 - 1.5 * 0.02, 1e-12);
   all_ok &= AssertNear("S1 Short SL", V11_CalcInitialStop(-1, 0, h_st, l_st, c_st, atr_v, lo_out, up_out, p), 1.08 + 1.5 * 0.02, 1e-12);
   p.stop_mode = STOP_BEYOND_BAND;
   // Lowest low of last 5 bars [0..4] = 1.06; min(1.075, 1.06) - 0.25*0.02 = 1.055
   all_ok &= AssertNear("S2 Long SL",  V11_CalcInitialStop( 1, 0, h_st, l_st, c_st, atr_v, lo_out, up_out, p), 1.06 - 0.25 * 0.02, 1e-12);
   // Highest high of last 5 bars [0..4] = 1.15; max(1.145, 1.15) + 0.25*0.02 = 1.155
   all_ok &= AssertNear("S2 Short SL", V11_CalcInitialStop(-1, 0, h_st, l_st, c_st, atr_v, lo_out, up_out, p), 1.15 + 0.25 * 0.02, 1e-12);

   // 4. Full-series vs Incremental equivalence test over synthetic 650-bar oscillating series
   p.SetDefaults();
   int N = 650;
   double syn_h[], syn_l[], syn_c[];
   ArrayResize(syn_h, N); ArraySetAsSeries(syn_h, true);
   ArrayResize(syn_l, N); ArraySetAsSeries(syn_l, true);
   ArrayResize(syn_c, N); ArraySetAsSeries(syn_c, true);
   for(int i = N - 1; i >= 0; i--)
   {
      int t = (N - 1) - i;
      double base = 1.00 + 0.0002 * t + 0.025 * MathSin(t * 0.13) + 0.008 * MathCos(t * 0.41);
      double rng  = 0.003 + 0.002 * MathAbs(MathSin(t * 0.27));
      syn_c[i] = base;
      syn_h[i] = base + rng;
      syn_l[i] = base - rng;
   }

   V11_SeriesData full_sd;
   all_ok &= AssertBool("Full series compute", V11_ComputeAllSeries(syn_h, syn_l, syn_c, N, p, full_sd), true);

   // Initialize incremental at t_end = 550 (leaving 100 bars to step forward)
   int split_bars = 550;
   double init_h[], init_l[], init_c[];
   ArrayResize(init_h, split_bars); ArraySetAsSeries(init_h, true);
   ArrayResize(init_l, split_bars); ArraySetAsSeries(init_l, true);
   ArrayResize(init_c, split_bars); ArraySetAsSeries(init_c, true);
   int shift = N - split_bars; // 100
   for(int i = 0; i < split_bars; i++)
   {
      init_h[i] = syn_h[i + shift];
      init_l[i] = syn_l[i + shift];
      init_c[i] = syn_c[i + shift];
   }

   V11_IncrementalState inc;
   V11_BarSnapshot snap;
   all_ok &= AssertBool("Inc init ok", V11_InitIncremental(init_h, init_l, init_c, split_bars, p, inc, snap), true);
   all_ok &= AssertNear("Inc init mean_line", snap.mean_line, full_sd.mean_line[shift], 1e-12);
   all_ok &= AssertNear("Inc init t_stat",    snap.t_stat,    full_sd.t_stat[shift],    1e-12);

   int slice_len = 2 * p.df_len + 4;
   double sl_h[], sl_l[], sl_c[];
   ArrayResize(sl_h, slice_len); ArraySetAsSeries(sl_h, true);
   ArrayResize(sl_l, slice_len); ArraySetAsSeries(sl_l, true);
   ArrayResize(sl_c, slice_len); ArraySetAsSeries(sl_c, true);

   double max_diff = 0.0;
   int    dir_mism = 0;
   for(int b = shift - 1; b >= 0; b--)
   {
      for(int k = 0; k < slice_len; k++)
      {
         sl_h[k] = syn_h[b + k];
         sl_l[k] = syn_l[b + k];
         sl_c[k] = syn_c[b + k];
      }
      if(!V11_StepIncremental(sl_h, sl_l, sl_c, slice_len, p, inc, snap))
      {
         all_ok = false;
         break;
      }
      max_diff = MathMax(max_diff, MathAbs(snap.mean_line  - full_sd.mean_line[b]));
      max_diff = MathMax(max_diff, MathAbs(snap.mean_range - full_sd.mean_range[b]));
      max_diff = MathMax(max_diff, MathAbs(snap.lo_inner   - full_sd.lo_inner[b]));
      max_diff = MathMax(max_diff, MathAbs(snap.up_inner   - full_sd.up_inner[b]));
      max_diff = MathMax(max_diff, MathAbs(snap.lo_outer   - full_sd.lo_outer[b]));
      max_diff = MathMax(max_diff, MathAbs(snap.up_outer   - full_sd.up_outer[b]));
      max_diff = MathMax(max_diff, MathAbs(snap.atr        - full_sd.atr[b]));
      max_diff = MathMax(max_diff, MathAbs(snap.t_stat     - full_sd.t_stat[b]));
      max_diff = MathMax(max_diff, MathAbs(snap.t_pct      - full_sd.t_pct[b]));
      if(snap.df_hook != full_sd.df_hook[b] || snap.raw_dir != full_sd.raw_dir[b])
         dir_mism++;
   }
   all_ok &= AssertNear("Inc vs Full max diff", max_diff, 0.0, 1e-11);
   all_ok &= AssertInt("Inc vs Full dir mismatches", dir_mism, 0);

   if(all_ok)
      Print("V11_Debug: ALL indicator & incremental unit tests PASSED.");
   else
      Print("V11_Debug: ONE OR MORE unit tests FAILED!");
   return all_ok;
}

//+------------------------------------------------------------------+
//| Parse timestamp string or Unix epoch seconds into datetime       |
//+------------------------------------------------------------------+
datetime ParseTimeField(const string raw)
{
   string s = raw;
   StringTrimLeft(s);
   StringTrimRight(s);
   if(s == "")
      return 0;

   bool all_digits = true;
   int slen = StringLen(s);
   for(int i = 0; i < slen; i++)
   {
      ushort ch = StringGetCharacter(s, i);
      if(ch < '0' || ch > '9') { all_digits = false; break; }
   }
   if(all_digits)
   {
      long ts = StringToInteger(s);
      if(ts > 100000000000)
         ts /= 1000;
      return (datetime)ts;
   }

   StringReplace(s, "T", " ");
   StringReplace(s, "Z", "");
   StringReplace(s, "-", ".");
   if(StringLen(s) > 19)
      s = StringSubstr(s, 0, 19);
   return StringToTime(s);
}

//+------------------------------------------------------------------+
//| Load OHLC rows from a CSV file into series-ordered arrays        |
//+------------------------------------------------------------------+
bool LoadOHLCFromCSV(const string filename, datetime &time_arr[], string &time_str_arr[],
                     double &open[], double &high[], double &low[], double &close[], int &out_count)
{
   int flags = FILE_READ | FILE_TXT | FILE_ANSI;
   int fh = FileOpen(filename, flags);
   if(fh == INVALID_HANDLE)
      fh = FileOpen(filename, flags | FILE_COMMON);

   if(fh == INVALID_HANDLE)
   {
      PrintFormat("V11_Debug: Unable to open input CSV '%s' (checked MQL5\\Files and Common\\Files). err=%d",
                  filename, GetLastError());
      return false;
   }

   datetime tmp_t[];
   string   tmp_ts[];
   double   tmp_o[], tmp_h[], tmp_l[], tmp_c[];
   int cap = 0, n = 0;

   while(!FileIsEnding(fh))
   {
      string line = FileReadString(fh);
      StringTrimLeft(line);
      StringTrimRight(line);
      if(line == "")
         continue;

      string cols[];
      int ncols = StringSplit(line, ',', cols);
      if(ncols < 5)
         continue;

      string o_str = cols[1];
      StringTrimLeft(o_str);
      ushort first_ch = (StringLen(o_str) > 0) ? StringGetCharacter(o_str, 0) : 0;
      if((first_ch < '0' || first_ch > '9') && first_ch != '-' && first_ch != '.')
         continue;

      if(n >= cap)
      {
         cap = (cap == 0) ? 4096 : cap * 2;
         ArrayResize(tmp_t, cap);
         ArrayResize(tmp_ts, cap);
         ArrayResize(tmp_o, cap);
         ArrayResize(tmp_h, cap);
         ArrayResize(tmp_l, cap);
         ArrayResize(tmp_c, cap);
      }

      string raw_time = cols[0];
      StringTrimLeft(raw_time);
      StringTrimRight(raw_time);

      tmp_ts[n] = raw_time;
      tmp_t[n]  = ParseTimeField(raw_time);
      tmp_o[n]  = StringToDouble(cols[1]);
      tmp_h[n]  = StringToDouble(cols[2]);
      tmp_l[n]  = StringToDouble(cols[3]);
      tmp_c[n]  = StringToDouble(cols[4]);
      n++;
   }
   FileClose(fh);

   if(n <= 0)
   {
      Print("V11_Debug: No valid OHLC rows found in input CSV.");
      return false;
   }

   bool oldest_first = (n == 1) || (tmp_t[n - 1] >= tmp_t[0]);

   ArrayResize(time_arr, n);     ArraySetAsSeries(time_arr, true);
   ArrayResize(time_str_arr, n); ArraySetAsSeries(time_str_arr, true);
   ArrayResize(open, n);         ArraySetAsSeries(open, true);
   ArrayResize(high, n);         ArraySetAsSeries(high, true);
   ArrayResize(low, n);          ArraySetAsSeries(low, true);
   ArrayResize(close, n);        ArraySetAsSeries(close, true);

   for(int i = 0; i < n; i++)
   {
      int src = oldest_first ? (n - 1 - i) : i;
      time_arr[i]     = tmp_t[src];
      time_str_arr[i] = tmp_ts[src];
      open[i]         = tmp_o[src];
      high[i]         = tmp_h[src];
      low[i]          = tmp_l[src];
      close[i]        = tmp_c[src];
   }

   out_count = n;
   PrintFormat("V11_Debug: Loaded %d OHLC rows from '%s' (oldest_first=%s).",
               n, filename, (oldest_first ? "true" : "false"));
   return true;
}

//+------------------------------------------------------------------+
//| Format float or "na"                                             |
//+------------------------------------------------------------------+
string FmtVal(double v, int digits = 8)
{
   if(v == EMPTY_VALUE || !MathIsValidNumber(v))
      return "na";
   return DoubleToString(v, digits);
}

//+------------------------------------------------------------------+
//| Script entry point                                               |
//+------------------------------------------------------------------+
void OnStart()
{
   if(inp_run_unit_tests)
   {
      if(!RunV11UnitTests())
         Print("V11_Debug: Continuing despite unit test warning.");
   }

   V11_Params p;
   p.SetDefaults();
   p.mrc_len   = mrc_len;
   p.mult_in   = mult_in;
   p.mult_out  = mult_out;
   p.need_band = need_band;
   p.touch_win = touch_win;
   p.df_len    = df_len;
   p.df_tol    = df_tol;
   p.norm_len  = norm_len;
   p.pct_cut   = pct_cut;
   p.atr_len   = atr_len;
   p.sl_atr    = sl_atr;

   datetime time_arr[];
   string   time_str_arr[];
   double   open[], high[], low[], close[];
   int      count = 0;

   if(inp_use_csv_input)
   {
      if(!LoadOHLCFromCSV(inp_input_csv_name, time_arr, time_str_arr, open, high, low, close, count))
         return;
   }
   else
   {
      int avail = iBars(_Symbol, PERIOD_H1) - 1;
      int start_shift = iBarShift(_Symbol, PERIOD_H1, inp_start_date, false);
      if(start_shift < 1)
         start_shift = avail;

      int min_warm  = V11_MinWarmupBars(p);
      int need_bars = start_shift + MathMax(inp_warmup_bars, min_warm + 500);
      count = MathMin(avail, need_bars);

      MqlRates rates[];
      ArraySetAsSeries(rates, true);
      int copied = CopyRates(_Symbol, PERIOD_H1, 1, count, rates);
      if(copied <= min_warm + 10)
      {
         PrintFormat("V11_Debug: Insufficient H1 bars on %s (copied=%d).", _Symbol, copied);
         return;
      }
      count = copied;

      ArrayResize(time_arr, count);     ArraySetAsSeries(time_arr, true);
      ArrayResize(time_str_arr, count); ArraySetAsSeries(time_str_arr, true);
      ArrayResize(open, count);         ArraySetAsSeries(open, true);
      ArrayResize(high, count);         ArraySetAsSeries(high, true);
      ArrayResize(low, count);          ArraySetAsSeries(low, true);
      ArrayResize(close, count);        ArraySetAsSeries(close, true);

      for(int i = 0; i < count; i++)
      {
         time_arr[i]     = rates[i].time;
         time_str_arr[i] = TimeToString(rates[i].time, TIME_DATE | TIME_MINUTES);
         open[i]         = rates[i].open;
         high[i]         = rates[i].high;
         low[i]          = rates[i].low;
         close[i]        = rates[i].close;
      }
   }

   int min_warm = V11_MinWarmupBars(p);
   if(count <= min_warm + 2)
   {
      PrintFormat("V11_Debug: Not enough bars (%d) for warmup (%d).", count, min_warm);
      return;
   }

   V11_SeriesData sd;
   if(!V11_ComputeAllSeries(high, low, close, count, p, sd))
   {
      Print("V11_Debug: V11_ComputeAllSeries failed.");
      return;
   }

   int fh_local  = FileOpen(inp_output_csv_name, FILE_WRITE | FILE_TXT | FILE_ANSI);
   int fh_common = FileOpen(inp_output_csv_name, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh_local == INVALID_HANDLE && fh_common == INVALID_HANDLE)
   {
      PrintFormat("V11_Debug: Failed to open output CSV '%s' (err=%d).", inp_output_csv_name, GetLastError());
      return;
   }

   string header = "time,open,high,low,close,mean_line,mean_range,lo_inner,up_inner,lo_outer,up_outer,atr,t_stat,df_hook,signal";
   if(fh_local  != INVALID_HANDLE) FileWriteString(fh_local,  header + "\r\n");
   if(fh_common != INVALID_HANDLE) FileWriteString(fh_common, header + "\r\n");

   V11_SimState st;
   st.Reset();
   int start_b      = count - 1 - min_warm;
   int rows_written = 0;
   int px_digits    = inp_use_csv_input ? 5 : _Digits;

   for(int b = start_b; b >= 0; b--)
   {
      int sig = V11_SimStepBar(b, open, high, low, close, sd, p, st);

      bool emit_row = (time_arr[b] == 0) || (time_arr[b] >= inp_start_date);
      if(emit_row)
      {
         string line = StringFormat("%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%d,%d",
                                    time_str_arr[b],
                                    DoubleToString(open[b],  px_digits),
                                    DoubleToString(high[b],  px_digits),
                                    DoubleToString(low[b],   px_digits),
                                    DoubleToString(close[b], px_digits),
                                    FmtVal(sd.mean_line[b],  8),
                                    FmtVal(sd.mean_range[b], 8),
                                    FmtVal(sd.lo_inner[b],   8),
                                    FmtVal(sd.up_inner[b],   8),
                                    FmtVal(sd.lo_outer[b],   8),
                                    FmtVal(sd.up_outer[b],   8),
                                    FmtVal(sd.atr[b],        8),
                                    FmtVal(sd.t_stat[b],     8),
                                    (sd.df_hook[b] ? 1 : 0),
                                    sig);
         if(fh_local  != INVALID_HANDLE) FileWriteString(fh_local,  line + "\r\n");
         if(fh_common != INVALID_HANDLE) FileWriteString(fh_common, line + "\r\n");
         rows_written++;
      }
   }

   if(fh_local  != INVALID_HANDLE) FileClose(fh_local);
   if(fh_common != INVALID_HANDLE) FileClose(fh_common);

   PrintFormat("V11_Debug: Wrote %d bars to '%s' (total bars=%d, start_b=%d).",
               rows_written, inp_output_csv_name, count, start_b);
}
//+------------------------------------------------------------------+
