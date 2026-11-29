//+------------------------------------------------------------------+
//|                                                  V11_Channel.mqh |
//|     Exact Pine Script v5 math for TVR_V11_HOOK (SuperSmoother)   |
//|     Reuses V12_Indicators.mqh for ATR, DF gauge, PctRank, H/L    |
//+------------------------------------------------------------------+
#property copyright "V11 Backtest"
#property strict

#ifndef __V11_CHANNEL_MQH__
#define __V11_CHANNEL_MQH__

#include "../V12_Indicators.mqh"

#define V11_PI (2.0 * MathArcsin(1.0))

//+------------------------------------------------------------------+
//| Backtest exit & stop mode enums                                  |
//+------------------------------------------------------------------+
enum ENUM_V11_EXIT_MODE
{
   EXIT_INNER_FULL = 0, // A: Inner full
   EXIT_HALF_BE    = 1, // B: Half + BE
   EXIT_BE_ONLY    = 2  // C: BE only
};

enum ENUM_V11_STOP_MODE
{
   STOP_ATR         = 0, // S1: ATR (1.5 x ATR)
   STOP_BEYOND_BAND = 1  // S2: Beyond the band
};

//+------------------------------------------------------------------+
//| Strategy parameter bundle (defaults = live TVR_MASTER_ENGINE)    |
//+------------------------------------------------------------------+
struct V11_Params
{
   int                mrc_len;
   double             mult_in;
   double             mult_out;
   bool               need_band;
   int                touch_win;
   int                dir_len;
   int                df_len;
   double             df_tol;
   int                norm_len;
   double             pct_cut;
   int                atr_len;
   double             sl_atr;
   int                s2_bars;
   double             s2_buf;
   int                slope_bars;
   ENUM_V11_EXIT_MODE exit_mode;
   ENUM_V11_STOP_MODE stop_mode;

   void SetDefaults()
   {
      mrc_len    = 200;
      mult_in    = 1.0;
      mult_out   = 2.415;
      need_band  = true;
      touch_win  = 3;
      dir_len    = 20;
      df_len     = 100;
      df_tol     = 0.07;
      norm_len   = 200;
      pct_cut    = 85.0;
      atr_len    = 14;
      sl_atr     = 1.5;
      s2_bars    = 5;
      s2_buf     = 0.25;
      slope_bars = 20;
      exit_mode  = EXIT_INNER_FULL;
      stop_mode  = STOP_ATR;
   }
};

//+------------------------------------------------------------------+
//| Precomputed indicator buffers (series-indexed: [0] newest closed)|
//+------------------------------------------------------------------+
struct V11_SeriesData
{
   int    count;
   double mean_line[];
   double mean_range[];
   double lo_inner[];
   double up_inner[];
   double lo_outer[];
   double up_outer[];
   double atr[];
   double t_stat[];
   double t_pct[];
   bool   df_hook[];
   bool   touched_low[];
   bool   touched_high[];
   int    raw_dir[];
};

//+------------------------------------------------------------------+
//| Snapshot of a single closed bar for fast incremental EA stepping |
//+------------------------------------------------------------------+
struct V11_BarSnapshot
{
   bool   valid;
   double high_px;
   double low_px;
   double close_px;
   double mean_line;
   double mean_range;
   double lo_inner;
   double up_inner;
   double lo_outer;
   double up_outer;
   double atr;
   double t_stat;
   double t_pct;
   bool   df_hook;
   bool   touched_low;
   bool   touched_high;
   int    raw_dir;
   double slope_atr;

   void Reset()
   {
      valid        = false;
      high_px      = 0.0;
      low_px       = 0.0;
      close_px     = 0.0;
      mean_line    = EMPTY_VALUE;
      mean_range   = EMPTY_VALUE;
      lo_inner     = EMPTY_VALUE;
      up_inner     = EMPTY_VALUE;
      lo_outer     = EMPTY_VALUE;
      up_outer     = EMPTY_VALUE;
      atr          = EMPTY_VALUE;
      t_stat       = EMPTY_VALUE;
      t_pct        = EMPTY_VALUE;
      df_hook      = false;
      touched_low  = false;
      touched_high = false;
      raw_dir      = 0;
      slope_atr    = 0.0;
   }
};

//+------------------------------------------------------------------+
//| Incremental state for O(1) SuperSmoother/ATR + O(df_len) DF step |
//+------------------------------------------------------------------+
struct V11_IncrementalState
{
   bool   initialized;
   double c1;
   double c2;
   double c3;
   double mean_line_hist[64];
   double mean_range_hist[8];
   double atr_cur;
   double t_stat_hist[512];
   int    t_hist_len;
   bool   touch_low_bar[32];
   bool   touch_high_bar[32];

   void Reset()
   {
      initialized = false;
      c1 = 0.0; c2 = 0.0; c3 = 0.0;
      ArrayInitialize(mean_line_hist, EMPTY_VALUE);
      ArrayInitialize(mean_range_hist, EMPTY_VALUE);
      atr_cur = EMPTY_VALUE;
      ArrayInitialize(t_stat_hist, EMPTY_VALUE);
      t_hist_len = 0;
      ArrayInitialize(touch_low_bar, false);
      ArrayInitialize(touch_high_bar, false);
   }
};

//+------------------------------------------------------------------+
//| Pine-style Mode A + S1 position simulator for V11_Debug          |
//+------------------------------------------------------------------+
struct V11_SimState
{
   int    pos_dir; // 0 = flat, 1 = long, -1 = short
   double stop_px;
   double tp_px;

   void Reset()
   {
      pos_dir = 0;
      stop_px = EMPTY_VALUE;
      tp_px   = EMPTY_VALUE;
   }
};

//+------------------------------------------------------------------+
//| Minimum history bars needed before all indicators are valid      |
//+------------------------------------------------------------------+
int V11_MinWarmupBars(const V11_Params &p)
{
   int df_warm  = 2 * p.df_len + p.norm_len + 2;
   int max_warm = MathMax(p.atr_len, df_warm);
   max_warm     = MathMax(max_warm, p.touch_win + 4);
   max_warm     = MathMax(max_warm, p.slope_bars + 4);
   max_warm     = MathMax(max_warm, p.s2_bars + 2);
   return max_warm;
}

//+------------------------------------------------------------------+
//| SuperSmoother 2-pole Ehlers coefficients                         |
//+------------------------------------------------------------------+
void V11_SuperSmootherCoeffs(int len, double &c1, double &c2, double &c3)
{
   double arg = MathSqrt(2.0) * V11_PI / (double)len;
   double a1  = MathExp(-arg);
   double b1  = 2.0 * a1 * MathCos(arg);
   c3 = -a1 * a1;
   c2 = b1;
   c1 = 1.0 - c2 - c3;
}

//+------------------------------------------------------------------+
//| Recursive SuperSmoother matching Pine nz(ss[1], src[1]) seed     |
//+------------------------------------------------------------------+
bool V11_CalcSuperSmootherSeries(const double &src[], int count, int len, double &ss_out[])
{
   if(count < 3 || len <= 0 || ArraySize(src) < count)
      return false;

   double c1, c2, c3;
   V11_SuperSmootherCoeffs(len, c1, c2, c3);

   ArrayResize(ss_out, count);
   ArraySetAsSeries(ss_out, true);
   ArrayInitialize(ss_out, EMPTY_VALUE);

   // In Pine: bar 0 (idx=count-1) & bar 1 (idx=count-2) have na in ss[2]/src[2] -> na
   for(int idx = count - 3; idx >= 0; idx--)
   {
      double x0 = src[idx];
      if(x0 == EMPTY_VALUE || !MathIsValidNumber(x0))
         continue;

      double s1 = (ss_out[idx + 1] != EMPTY_VALUE) ? ss_out[idx + 1] : src[idx + 1];
      double s2 = (ss_out[idx + 2] != EMPTY_VALUE) ? ss_out[idx + 2] : src[idx + 2];
      if(s1 == EMPTY_VALUE || s2 == EMPTY_VALUE)
         continue;

      ss_out[idx] = c1 * x0 + c2 * s1 + c3 * s2;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Pure SuperSmoother channel (mean_line, mean_range, inner/outer)  |
//+------------------------------------------------------------------+
bool V11_CalcChannelSeries(const double &high[], const double &low[], const double &close[],
                           int count, const V11_Params &p,
                           double &mean_line[], double &mean_range[],
                           double &lo_inner[], double &up_inner[],
                           double &lo_outer[], double &up_outer[])
{
   if(count < 3 || ArraySize(high) < count || ArraySize(low) < count || ArraySize(close) < count)
      return false;

   double hlc3[];
   double tr[];
   ArrayResize(hlc3, count); ArraySetAsSeries(hlc3, true);
   ArrayResize(tr, count);   ArraySetAsSeries(tr, true);

   for(int i = count - 1; i >= 0; i--)
   {
      hlc3[i] = (high[i] + low[i] + close[i]) / 3.0;
      tr[i]   = V12_TrueRange(high, low, close, i, count);
   }

   if(!V11_CalcSuperSmootherSeries(hlc3, count, p.mrc_len, mean_line))
      return false;
   if(!V11_CalcSuperSmootherSeries(tr, count, p.mrc_len, mean_range))
      return false;

   ArrayResize(lo_inner, count); ArraySetAsSeries(lo_inner, true); ArrayInitialize(lo_inner, EMPTY_VALUE);
   ArrayResize(up_inner, count); ArraySetAsSeries(up_inner, true); ArrayInitialize(up_inner, EMPTY_VALUE);
   ArrayResize(lo_outer, count); ArraySetAsSeries(lo_outer, true); ArrayInitialize(lo_outer, EMPTY_VALUE);
   ArrayResize(up_outer, count); ArraySetAsSeries(up_outer, true); ArrayInitialize(up_outer, EMPTY_VALUE);

   for(int i = count - 1; i >= 0; i--)
   {
      if(mean_line[i] == EMPTY_VALUE || mean_range[i] == EMPTY_VALUE)
         continue;

      double band_in  = mean_range[i] * V11_PI * p.mult_in;
      double band_out = mean_range[i] * V11_PI * p.mult_out;
      up_inner[i] = mean_line[i] + band_in;
      lo_inner[i] = mean_line[i] - band_in;
      up_outer[i] = mean_line[i] + band_out;
      lo_outer[i] = mean_line[i] - band_out;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Precompute all V11 indicator & trigger series over OHLC buffers  |
//+------------------------------------------------------------------+
bool V11_ComputeAllSeries(const double &high[], const double &low[], const double &close[],
                          int count, const V11_Params &p, V11_SeriesData &out)
{
   if(count <= V11_MinWarmupBars(p))
      return false;

   out.count = count;
   if(!V11_CalcChannelSeries(high, low, close, count, p,
                             out.mean_line, out.mean_range,
                             out.lo_inner, out.up_inner,
                             out.lo_outer, out.up_outer))
      return false;

   if(!V12_CalcATRSeries(high, low, close, count, p.atr_len, out.atr))
      return false;
   if(!V12_CalcDFSeries(close, count, p.df_len, out.t_stat))
      return false;

   ArrayResize(out.t_pct, count);        ArraySetAsSeries(out.t_pct, true);        ArrayInitialize(out.t_pct, EMPTY_VALUE);
   ArrayResize(out.df_hook, count);      ArraySetAsSeries(out.df_hook, true);      ArrayInitialize(out.df_hook, false);
   ArrayResize(out.touched_low, count);  ArraySetAsSeries(out.touched_low, true);  ArrayInitialize(out.touched_low, false);
   ArrayResize(out.touched_high, count); ArraySetAsSeries(out.touched_high, true); ArrayInitialize(out.touched_high, false);
   ArrayResize(out.raw_dir, count);      ArraySetAsSeries(out.raw_dir, true);      ArrayInitialize(out.raw_dir, 0);

   for(int b = count - 1; b >= 0; b--)
   {
      if(b + p.norm_len <= count && out.t_stat[b + p.norm_len - 1] != EMPTY_VALUE)
      {
         out.t_pct[b] = V12_CalcPctRank(out.t_stat, b, p.norm_len);
         double prev_t  = (b + 1 < count && out.t_stat[b + 1] != EMPTY_VALUE) ? out.t_stat[b + 1] : 0.0;
         double t_delta = out.t_stat[b] - prev_t;
         if(out.t_pct[b] != EMPTY_VALUE)
            out.df_hook[b] = (out.t_stat[b] > 0.0) && (out.t_pct[b] >= p.pct_cut) && (t_delta < -p.df_tol);
      }

      bool t_lo = false;
      bool t_hi = false;
      for(int k = 0; k <= p.touch_win; k++)
      {
         int idx = b + k;
         if(idx >= count)
            break;
         if(out.lo_outer[idx] != EMPTY_VALUE && low[idx] <= out.lo_outer[idx])
            t_lo = true;
         if(out.up_outer[idx] != EMPTY_VALUE && high[idx] >= out.up_outer[idx])
            t_hi = true;
      }
      out.touched_low[b]  = t_lo;
      out.touched_high[b] = t_hi;

      if(out.df_hook[b])
      {
         if(p.need_band)
         {
            if(t_lo && !t_hi)
               out.raw_dir[b] = 1;
            else if(t_hi && !t_lo)
               out.raw_dir[b] = -1;
         }
         else if(b + p.dir_len < count)
         {
            out.raw_dir[b] = (close[b] < close[b + p.dir_len]) ? 1 : -1;
         }
      }
   }
   return true;
}

//+------------------------------------------------------------------+
//| Calculate initial stop level for S1 (ATR) or S2 (Beyond band)    |
//+------------------------------------------------------------------+
double V11_CalcInitialStop(int dir, int b, const double &high[], const double &low[], const double &close[],
                           double atr_val, double lo_outer_val, double up_outer_val, const V11_Params &p)
{
   if(dir == 0 || atr_val == EMPTY_VALUE)
      return EMPTY_VALUE;

   if(p.stop_mode == STOP_ATR)
   {
      return (dir > 0) ? (close[b] - p.sl_atr * atr_val)
                       : (close[b] + p.sl_atr * atr_val);
   }

   // STOP_BEYOND_BAND
   if(dir > 0)
   {
      double ll = V12_Lowest(low, b, p.s2_bars);
      if(ll == EMPTY_VALUE || lo_outer_val == EMPTY_VALUE)
         return EMPTY_VALUE;
      return MathMin(lo_outer_val, ll) - p.s2_buf * atr_val;
   }
   else
   {
      double hh = V12_Highest(high, b, p.s2_bars);
      if(hh == EMPTY_VALUE || up_outer_val == EMPTY_VALUE)
         return EMPTY_VALUE;
      return MathMax(up_outer_val, hh) + p.s2_buf * atr_val;
   }
}

//+------------------------------------------------------------------+
//| Helper: build bar snapshot from incremental state                |
//+------------------------------------------------------------------+
void V11_FillSnapshotFromInc(const double high_px, const double low_px, const double close_px,
                             const V11_Params &p, const V11_IncrementalState &inc, V11_BarSnapshot &snap)
{
   snap.Reset();
   if(!inc.initialized)
      return;

   double ml = inc.mean_line_hist[0];
   double mr = inc.mean_range_hist[0];
   double at = inc.atr_cur;
   double ts = inc.t_stat_hist[0];
   if(ml == EMPTY_VALUE || mr == EMPTY_VALUE || at == EMPTY_VALUE || ts == EMPTY_VALUE)
      return;

   double t_pct = V12_CalcPctRank(inc.t_stat_hist, 0, p.norm_len);
   if(t_pct == EMPTY_VALUE)
      return;

   double prev_t = (inc.t_stat_hist[1] != EMPTY_VALUE) ? inc.t_stat_hist[1] : 0.0;
   bool hook = (ts > 0.0) && (t_pct >= p.pct_cut) && ((ts - prev_t) < -p.df_tol);

   bool t_lo = false;
   bool t_hi = false;
   int win_lim = MathMin(p.touch_win, 31);
   for(int k = 0; k <= win_lim; k++)
   {
      if(inc.touch_low_bar[k])  t_lo = true;
      if(inc.touch_high_bar[k]) t_hi = true;
   }

   int dir = 0;
   if(hook && p.need_band)
   {
      if(t_lo && !t_hi)      dir = 1;
      else if(t_hi && !t_lo) dir = -1;
   }

   double band_in  = mr * V11_PI * p.mult_in;
   double band_out = mr * V11_PI * p.mult_out;

   snap.valid        = true;
   snap.high_px      = high_px;
   snap.low_px       = low_px;
   snap.close_px     = close_px;
   snap.mean_line    = ml;
   snap.mean_range   = mr;
   snap.lo_inner     = ml - band_in;
   snap.up_inner     = ml + band_in;
   snap.lo_outer     = ml - band_out;
   snap.up_outer     = ml + band_out;
   snap.atr          = at;
   snap.t_stat       = ts;
   snap.t_pct        = t_pct;
   snap.df_hook      = hook;
   snap.touched_low  = t_lo;
   snap.touched_high = t_hi;
   snap.raw_dir      = dir;

   double ml_past = (p.slope_bars < 64) ? inc.mean_line_hist[p.slope_bars] : EMPTY_VALUE;
   snap.slope_atr   = (ml_past != EMPTY_VALUE && at > 0.0) ? ((ml - ml_past) / at) : 0.0;
}

//+------------------------------------------------------------------+
//| Initialize fast incremental state over >= 3,000 closed bars      |
//+------------------------------------------------------------------+
bool V11_InitIncremental(const double &high[], const double &low[], const double &close[],
                         int count, const V11_Params &p, V11_IncrementalState &inc,
                         V11_BarSnapshot &latest_snap)
{
   inc.Reset();
   latest_snap.Reset();

   if(p.norm_len > 500 || p.slope_bars >= 64 || p.touch_win >= 32)
      return false;

   V11_SeriesData sd;
   if(!V11_ComputeAllSeries(high, low, close, count, p, sd))
      return false;

   V11_SuperSmootherCoeffs(p.mrc_len, inc.c1, inc.c2, inc.c3);

   int ml_keep = MathMin(64, count);
   for(int i = 0; i < ml_keep; i++)
      inc.mean_line_hist[i] = sd.mean_line[i];

   int mr_keep = MathMin(8, count);
   for(int i = 0; i < mr_keep; i++)
      inc.mean_range_hist[i] = sd.mean_range[i];

   inc.atr_cur    = sd.atr[0];
   inc.t_hist_len = MathMin(512, count);
   for(int i = 0; i < inc.t_hist_len; i++)
      inc.t_stat_hist[i] = sd.t_stat[i];

   int tw_keep = MathMin(32, count);
   for(int i = 0; i < tw_keep; i++)
   {
      inc.touch_low_bar[i]  = (sd.lo_outer[i] != EMPTY_VALUE && low[i]  <= sd.lo_outer[i]);
      inc.touch_high_bar[i] = (sd.up_outer[i] != EMPTY_VALUE && high[i] >= sd.up_outer[i]);
   }

   inc.initialized = true;
   V11_FillSnapshotFromInc(high[0], low[0], close[0], p, inc, latest_snap);
   return latest_snap.valid;
}

//+------------------------------------------------------------------+
//| Advance incremental state by one newly closed bar at index [0]   |
//| slice_count must be >= 2 * p.df_len + 2 (e.g. 204+)              |
//+------------------------------------------------------------------+
bool V11_StepIncremental(const double &high[], const double &low[], const double &close[],
                         int slice_count, const V11_Params &p, V11_IncrementalState &inc,
                         V11_BarSnapshot &snap)
{
   snap.Reset();
   if(!inc.initialized)
      return false;

   int min_slice = MathMax(2 * p.df_len + 2, MathMax(p.s2_bars, 2));
   if(slice_count < min_slice || ArraySize(high) < slice_count ||
      ArraySize(low) < slice_count || ArraySize(close) < slice_count)
      return false;

   double hlc3_0 = (high[0] + low[0] + close[0]) / 3.0;
   double tr_0   = V12_TrueRange(high, low, close, 0, slice_count);

   double ml_0 = inc.c1 * hlc3_0 + inc.c2 * inc.mean_line_hist[0]  + inc.c3 * inc.mean_line_hist[1];
   double mr_0 = inc.c1 * tr_0   + inc.c2 * inc.mean_range_hist[0] + inc.c3 * inc.mean_range_hist[1];

   for(int i = 63; i >= 1; i--)
      inc.mean_line_hist[i] = inc.mean_line_hist[i - 1];
   inc.mean_line_hist[0] = ml_0;

   for(int i = 7; i >= 1; i--)
      inc.mean_range_hist[i] = inc.mean_range_hist[i - 1];
   inc.mean_range_hist[0] = mr_0;

   double alpha = 1.0 / (double)p.atr_len;
   inc.atr_cur  = alpha * tr_0 + (1.0 - alpha) * inc.atr_cur;

   double df_buf[];
   int df_slice = 2 * p.df_len + 2;
   if(!V12_CalcDFSeries(close, df_slice, p.df_len, df_buf))
      return false;

   for(int i = 511; i >= 1; i--)
      inc.t_stat_hist[i] = inc.t_stat_hist[i - 1];
   inc.t_stat_hist[0] = df_buf[0];

   double lo_out_0 = ml_0 - mr_0 * V11_PI * p.mult_out;
   double up_out_0 = ml_0 + mr_0 * V11_PI * p.mult_out;

   for(int i = 31; i >= 1; i--)
   {
      inc.touch_low_bar[i]  = inc.touch_low_bar[i - 1];
      inc.touch_high_bar[i] = inc.touch_high_bar[i - 1];
   }
   inc.touch_low_bar[0]  = (low[0]  <= lo_out_0);
   inc.touch_high_bar[0] = (high[0] >= up_out_0);

   V11_FillSnapshotFromInc(high[0], low[0], close[0], p, inc, snap);
   return snap.valid;
}

//+------------------------------------------------------------------+
//| Pine-exact Mode A + S1 bar step for V11_Debug signal parity      |
//+------------------------------------------------------------------+
int V11_SimStepBar(int b, const double &open[], const double &high[], const double &low[],
                   const double &close[], const V11_SeriesData &sd, const V11_Params &p,
                   V11_SimState &st)
{
   if(sd.mean_line[b] == EMPTY_VALUE || sd.lo_inner[b] == EMPTY_VALUE ||
      sd.up_inner[b] == EMPTY_VALUE || sd.atr[b] == EMPTY_VALUE ||
      sd.t_stat[b] == EMPTY_VALUE || sd.t_pct[b] == EMPTY_VALUE)
   {
      return 0;
   }

   // 1. Intrabar exit on bar b using previous bar's stop_px and tp_px (Pine strategy.exit)
   if(st.pos_dir == 1)
   {
      bool hit_sl = (st.stop_px != EMPTY_VALUE && low[b]  <= st.stop_px);
      bool hit_tp = (st.tp_px   != EMPTY_VALUE && high[b] >= st.tp_px);
      if(hit_sl || hit_tp)
         st.Reset();
   }
   else if(st.pos_dir == -1)
   {
      bool hit_sl = (st.stop_px != EMPTY_VALUE && high[b] >= st.stop_px);
      bool hit_tp = (st.tp_px   != EMPTY_VALUE && low[b]  <= st.tp_px);
      if(hit_sl || hit_tp)
         st.Reset();
   }

   // 2. Closed-bar entry signal (only when flat at bar close, matching Pine)
   int sig = 0;
   if(st.pos_dir == 0)
   {
      bool go_long  = (sd.raw_dir[b] == 1)  && (close[b] < sd.lo_inner[b]);
      bool go_short = (sd.raw_dir[b] == -1) && (close[b] > sd.up_inner[b]);
      if(go_long)
      {
         sig        = 1;
         st.pos_dir = 1;
         st.stop_px = close[b] - p.sl_atr * sd.atr[b];
         st.tp_px   = sd.lo_inner[b];
      }
      else if(go_short)
      {
         sig        = -1;
         st.pos_dir = -1;
         st.stop_px = close[b] + p.sl_atr * sd.atr[b];
         st.tp_px   = sd.up_inner[b];
      }
   }
   else
   {
      // Update moving inner-band target for next bar
      st.tp_px = (st.pos_dir == 1) ? sd.lo_inner[b] : sd.up_inner[b];
   }

   return sig;
}

#endif // __V11_CHANNEL_MQH__
