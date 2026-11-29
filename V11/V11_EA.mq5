//+------------------------------------------------------------------+
//|                                                       V11_EA.mq5 |
//|   Backtest-only MT5 Expert Advisor for TVR_V11_HOOK (live rules) |
//+------------------------------------------------------------------+
#property copyright "V11 Backtest"
#property version   "1.00"
#property strict

#include "../V12_Indicators.mqh"
#include "V11_Channel.mqh"

//+------------------------------------------------------------------+
//| Strategy & Backtest Inputs                                       |
//+------------------------------------------------------------------+
input group "Backtest Modes"
input ENUM_V11_EXIT_MODE exit_mode       = EXIT_INNER_FULL; // Exit mode (A: Inner full, B: Half+BE, C: BE only)
input ENUM_V11_STOP_MODE stop_mode       = STOP_ATR;        // Stop mode (S1: ATR, S2: Beyond band)
input bool               lock_after_loss = true;            // Block same-dir re-entry after full stop until mean touch

input group "TVR V11 Channel & Trigger (live TVR_MASTER_ENGINE settings)"
input int           mrc_len   = 200;    // Lookback
input double        mult_in   = 1.0;    // Inner band (x pi)
input double        mult_out  = 2.415;  // Outer band (x pi)
input bool          need_band = true;   // Require an outer band touch
input int           touch_win = 3;      // Band touch within (bars) of the hook

input group "DF Gauge & Stop Parameters"
input int           df_len     = 100;   // DF window
input double        df_tol     = 0.07;  // Flatness tolerance
input int           norm_len   = 200;   // Percentile lookback
input double        pct_cut    = 85.0;  // Percentile cutoff (%)
input int           atr_len    = 14;    // ATR length
input double        sl_atr     = 1.5;   // S1 stop (x ATR)
input int           s2_bars    = 5;     // S2 extreme lookback (bars)
input double        s2_buf     = 0.25;  // S2 buffer (x ATR)
input int           slope_bars = 20;    // Mean line slope lookback (bars)

input group "Execution & Logging"
input double        fixed_lot             = 0.10;  // Fixed lot size
input ulong         magic                 = 1111;  // EA Magic Number
input int           slippage_points       = 50;    // Max slippage (points)
input double        extra_comm_per_lot_rt = 0.0;   // Fallback RT commission USD/lot if broker_comm == 0
input string        out_csv_name          = "";    // Output CSV in Common\Files (empty = auto)

//+------------------------------------------------------------------+
//| Logged trade record                                              |
//+------------------------------------------------------------------+
struct V11_TradeRecord
{
   int      trade_no;
   string   dir_str;
   datetime entry_time;
   datetime exit_time;
   double   entry_px;
   double   exit_px;
   double   init_sl;
   double   init_tp;
   double   lot;
   double   init_risk_usd;
   double   gross_profit;
   double   broker_comm;
   double   applied_comm;
   double   swap;
   double   net_profit;
   double   r_mult;
   double   slope_atr;
   bool     beyond_outer;
   double   mae_r;
   double   mfe_r;
   int      bars_held;
   string   exit_reason;
   bool     partial_hit;
   double   partial_px;
};

//+------------------------------------------------------------------+
//| Global State                                                     |
//+------------------------------------------------------------------+
ENUM_ORDER_TYPE_FILLING g_filling_mode = ORDER_FILLING_IOC;
V11_Params           g_params;
V11_IncrementalState g_inc;
datetime             g_last_bar_time = 0;

// Pending entry state (evaluated at closed bar t, executed at t+1 open)
int                  g_pend_dir          = 0;
datetime             g_pend_bar_time     = 0;
double               g_pend_sl           = 0.0;
double               g_pend_inner        = 0.0;
double               g_pend_mean         = 0.0;
double               g_pend_slope_atr    = 0.0;
bool                 g_pend_beyond_outer = false;
datetime             g_retry_after_time  = 0;

// Active position state
bool                 g_trade_active       = false;
ulong                g_ticket             = 0;
long                 g_pos_id             = 0;
int                  g_trade_dir          = 0;
datetime             g_entry_time         = 0;
double               g_entry_px           = 0.0;
double               g_init_sl            = 0.0;
double               g_init_tp            = 0.0;
double               g_entry_lot          = 0.0;
double               g_init_stop_dist     = 0.0;
double               g_init_risk_usd      = 0.0;
double               g_slope_atr          = 0.0;
bool                 g_beyond_outer       = false;
double               g_cur_inner          = 0.0;
double               g_cur_mean           = 0.0;
double               g_mae_r              = 0.0;
double               g_mfe_r              = 0.0;
int                  g_bars_held          = 0;
bool                 g_inner_hit          = false;
bool                 g_be_active          = false;
bool                 g_be_armed           = false;
double               g_partial_px         = 0.0;
bool                 g_tp_sync_needed     = false;
bool                 g_tp_fallback_active = false;

V11_TradeRecord      g_trades[];
int                  g_trade_count    = 0;
bool                 g_lock_long      = false;
bool                 g_lock_short     = false;
int                  g_locked_signals = 0;

const int            V11_INIT_BARS = 3500;

//+------------------------------------------------------------------+
//| Mode code strings                                                |
//+------------------------------------------------------------------+
string ExitModeCode()
{
   if(exit_mode == EXIT_INNER_FULL) return "A";
   if(exit_mode == EXIT_HALF_BE)    return "B";
   return "C";
}

string StopModeCode()
{
   return (stop_mode == STOP_ATR) ? "S1" : "S2";
}

//+------------------------------------------------------------------+
//| Filling mode & trade helpers                                     |
//+------------------------------------------------------------------+
void ConfigureFillingMode()
{
   long filling = SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   if((filling & SYMBOL_FILLING_IOC) != 0)
      g_filling_mode = ORDER_FILLING_IOC;
   else if((filling & SYMBOL_FILLING_FOK) != 0)
      g_filling_mode = ORDER_FILLING_FOK;
   else
      g_filling_mode = ORDER_FILLING_RETURN;
}

bool IsTradeSessionOpen()
{
   if(SymbolInfoInteger(_Symbol, SYMBOL_TRADE_MODE) == SYMBOL_TRADE_MODE_DISABLED)
      return false;

   MqlDateTime dt;
   TimeCurrent(dt);
   int cur_sec = dt.hour * 3600 + dt.min * 60 + dt.sec;

   for(int s = 0; s < 10; s++)
   {
      datetime from_dt = 0, to_dt = 0;
      if(!SymbolInfoSessionTrade(_Symbol, (ENUM_DAY_OF_WEEK)dt.day_of_week, s, from_dt, to_dt))
         return (s == 0);

      int from_sec = (int)(from_dt % 86400);
      int to_sec   = (int)(to_dt % 86400);
      if(to_sec == 0 && to_dt > from_dt)
         to_sec = 86400;

      if(cur_sec >= from_sec && cur_sec < to_sec)
         return true;
   }
   return false;
}

int VolumeDigits(double step)
{
   if(step <= 0.0)
      return 2;
   int d = 0;
   double v = step;
   while(d < 8 && MathAbs(v - MathRound(v)) > 1e-8)
   {
      v *= 10.0;
      d++;
   }
   return d;
}

double NormalizeLot(double raw_lot)
{
   double min_lot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double max_lot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lot_step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(lot_step <= 0.0)
      lot_step = 0.01;

   double steps = MathFloor((raw_lot + 1e-9) / lot_step);
   double lot   = steps * lot_step;
   if(lot < min_lot) lot = min_lot;
   if(lot > max_lot) lot = max_lot;
   return NormalizeDouble(lot, VolumeDigits(lot_step));
}

bool SendOrderChecked(const MqlTradeRequest &req, MqlTradeResult &res, uint &out_retcode, const string action_name)
{
   ZeroMemory(res);
   out_retcode = 0;
   if(!OrderSend(req, res))
   {
      out_retcode = res.retcode;
      PrintFormat("V11_EA: %s OrderSend failed err=%d retcode=%u (%s)",
                  action_name, GetLastError(), res.retcode, res.comment);
      return false;
   }
   out_retcode = res.retcode;
   if(res.retcode != TRADE_RETCODE_DONE && res.retcode != TRADE_RETCODE_PLACED && res.retcode != TRADE_RETCODE_DONE_PARTIAL)
   {
      PrintFormat("V11_EA: %s rejected retcode=%u (%s)", action_name, res.retcode, res.comment);
      return false;
   }
   return true;
}

bool V11_CloseVolume(ulong ticket, ENUM_POSITION_TYPE pos_type, double vol, double &out_price, uint &out_retcode)
{
   out_price = 0.0;
   MqlTradeRequest req;
   MqlTradeResult  res;
   ZeroMemory(req);
   req.action       = TRADE_ACTION_DEAL;
   req.position     = ticket;
   req.symbol       = _Symbol;
   req.volume       = vol;
   req.type         = (pos_type == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
   req.price        = (pos_type == POSITION_TYPE_BUY)
                      ? SymbolInfoDouble(_Symbol, SYMBOL_BID)
                      : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   req.deviation    = (ulong)MathMax(0, slippage_points);
   req.magic        = magic;
   req.type_filling = g_filling_mode;

   if(!SendOrderChecked(req, res, out_retcode, "Close"))
      return false;
   out_price = (res.price > 0.0) ? res.price : req.price;
   return true;
}

bool V11_ModifySLTP(ulong ticket, double sl, double tp, uint &out_retcode)
{
   MqlTradeRequest req;
   MqlTradeResult  res;
   ZeroMemory(req);
   req.action   = TRADE_ACTION_SLTP;
   req.position = ticket;
   req.symbol   = _Symbol;
   req.sl       = sl;
   req.tp       = tp;
   req.magic    = magic;

   return SendOrderChecked(req, res, out_retcode, "Modify SL/TP");
}

bool FindOpenPosition(ulong &out_ticket, long &out_pos_id, ENUM_POSITION_TYPE &out_type,
                      double &out_sl, double &out_tp, double &out_open_px, double &out_vol)
{
   out_ticket  = 0;
   out_pos_id  = 0;
   out_type    = POSITION_TYPE_BUY;
   out_sl      = 0.0;
   out_tp      = 0.0;
   out_open_px = 0.0;
   out_vol     = 0.0;

   int total = PositionsTotal();
   for(int i = total - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(!PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != magic)
         continue;

      out_ticket  = ticket;
      out_pos_id  = PositionGetInteger(POSITION_IDENTIFIER);
      out_type    = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      out_sl      = PositionGetDouble(POSITION_SL);
      out_tp      = PositionGetDouble(POSITION_TP);
      out_open_px = PositionGetDouble(POSITION_PRICE_OPEN);
      out_vol     = PositionGetDouble(POSITION_VOLUME);
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Exact initial USD risk via OrderCalcProfit (handles crosses/CFD) |
//+------------------------------------------------------------------+
double CalcInitialRiskUSD(int dir, double lot, double entry_px, double sl_px)
{
   ENUM_ORDER_TYPE otype = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double prof = 0.0;
   if(OrderCalcProfit(otype, _Symbol, lot, entry_px, sl_px, prof) && MathAbs(prof) > 0.0)
      return MathAbs(prof);

   double tick_sz  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tick_val = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tick_sz > 0.0 && tick_val > 0.0)
      return (MathAbs(entry_px - sl_px) / tick_sz) * tick_val * lot;

   double csize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE);
   return MathAbs(entry_px - sl_px) * lot * csize;
}

//+------------------------------------------------------------------+
//| Update MAE/MFE R excursion from a market or fill price           |
//+------------------------------------------------------------------+
void UpdateExcursion(double px)
{
   if(!g_trade_active || g_init_stop_dist <= 0.0 || px <= 0.0)
      return;

   double fav_r = (g_trade_dir > 0)
                  ? ((px - g_entry_px) / g_init_stop_dist)
                  : ((g_entry_px - px) / g_init_stop_dist);
   if(fav_r > g_mfe_r)  g_mfe_r = fav_r;
   if(-fav_r > g_mae_r) g_mae_r = -fav_r;
}

//+------------------------------------------------------------------+
//| Reset active trade state                                         |
//+------------------------------------------------------------------+
void ClearActiveTradeState()
{
   g_trade_active       = false;
   g_ticket             = 0;
   g_pos_id             = 0;
   g_trade_dir          = 0;
   g_entry_time         = 0;
   g_entry_px           = 0.0;
   g_init_sl            = 0.0;
   g_init_tp            = 0.0;
   g_entry_lot          = 0.0;
   g_init_stop_dist     = 0.0;
   g_init_risk_usd      = 0.0;
   g_slope_atr          = 0.0;
   g_beyond_outer       = false;
   g_cur_inner          = 0.0;
   g_cur_mean           = 0.0;
   g_mae_r              = 0.0;
   g_mfe_r              = 0.0;
   g_bars_held          = 0;
   g_inner_hit          = false;
   g_be_active          = false;
   g_be_armed           = false;
   g_partial_px         = 0.0;
   g_tp_sync_needed     = false;
   g_tp_fallback_active = false;
}

//+------------------------------------------------------------------+
//| Finalize closed position from deal history and append log record |
//+------------------------------------------------------------------+
void FinalizeClosedTrade(const string explicit_reason)
{
   if(!g_trade_active || g_pos_id <= 0)
      return;

   if(!HistorySelectByPosition(g_pos_id))
   {
      ClearActiveTradeState();
      return;
   }

   int      deals       = HistoryDealsTotal();
   double   gross_prof  = 0.0;
   double   broker_comm = 0.0;
   double   swap_total  = 0.0;
   double   last_out_px = 0.0;
   datetime last_out_t  = 0;
   long     last_reason = -1;
   string   last_comm   = "";
   bool     has_out     = false;

   for(int i = 0; i < deals; i++)
   {
      ulong d_ticket = HistoryDealGetTicket(i);
      if(d_ticket == 0)
         continue;
      if(HistoryDealGetInteger(d_ticket, DEAL_POSITION_ID) != g_pos_id)
         continue;

      long entry_type = HistoryDealGetInteger(d_ticket, DEAL_ENTRY);
      gross_prof  += HistoryDealGetDouble(d_ticket, DEAL_PROFIT);
      broker_comm += HistoryDealGetDouble(d_ticket, DEAL_COMMISSION);
      swap_total  += HistoryDealGetDouble(d_ticket, DEAL_SWAP);

      if(entry_type == DEAL_ENTRY_OUT || entry_type == DEAL_ENTRY_OUT_BY)
      {
         double   d_px = HistoryDealGetDouble(d_ticket, DEAL_PRICE);
         datetime d_t  = (datetime)HistoryDealGetInteger(d_ticket, DEAL_TIME);
         UpdateExcursion(d_px);
         last_out_px = d_px;
         last_out_t  = d_t;
         last_reason = HistoryDealGetInteger(d_ticket, DEAL_REASON);
         last_comm   = HistoryDealGetString(d_ticket, DEAL_COMMENT);
         has_out     = true;
      }
   }

   if(!has_out)
      return;

   string reason_str = explicit_reason;
   if(reason_str == "")
   {
      if(last_reason == DEAL_REASON_TP)
         reason_str = (exit_mode == EXIT_INNER_FULL) ? "inner" : "mean";
      else if(last_reason == DEAL_REASON_SL)
         reason_str = g_be_active ? "BE" : "stop";
      else if(StringFind(last_comm, "end of test") >= 0)
         reason_str = "eod";
      else
         reason_str = g_be_active ? "BE" : "stop";
   }

   double applied_comm = broker_comm;
   if(MathAbs(broker_comm) < 1e-8 && extra_comm_per_lot_rt > 0.0)
      applied_comm = -extra_comm_per_lot_rt * g_entry_lot;

   double net_prof = gross_prof + applied_comm + swap_total;
   double r_mult   = (g_init_risk_usd > 0.0) ? (net_prof / g_init_risk_usd) : 0.0;

   int idx = g_trade_count;
   ArrayResize(g_trades, idx + 1);
   g_trades[idx].trade_no      = idx + 1;
   g_trades[idx].dir_str       = (g_trade_dir > 0) ? "BUY" : "SELL";
   g_trades[idx].entry_time    = g_entry_time;
   g_trades[idx].exit_time     = last_out_t;
   g_trades[idx].entry_px      = g_entry_px;
   g_trades[idx].exit_px       = last_out_px;
   g_trades[idx].init_sl       = g_init_sl;
   g_trades[idx].init_tp       = g_init_tp;
   g_trades[idx].lot           = g_entry_lot;
   g_trades[idx].init_risk_usd = g_init_risk_usd;
   g_trades[idx].gross_profit  = gross_prof;
   g_trades[idx].broker_comm   = broker_comm;
   g_trades[idx].applied_comm  = applied_comm;
   g_trades[idx].swap          = swap_total;
   g_trades[idx].net_profit    = net_prof;
   g_trades[idx].r_mult        = r_mult;
   g_trades[idx].slope_atr     = g_slope_atr;
   g_trades[idx].beyond_outer  = g_beyond_outer;
   g_trades[idx].mae_r         = g_mae_r;
   g_trades[idx].mfe_r         = g_mfe_r;
   g_trades[idx].bars_held     = g_bars_held;
   g_trades[idx].exit_reason   = reason_str;
   g_trades[idx].partial_hit   = g_inner_hit;
   g_trades[idx].partial_px    = g_partial_px;
   g_trade_count++;

   // Arm directional re-entry lock on a full initial-stop loss (not breakeven / partial inner hit)
   if(reason_str == "stop" && !g_be_active && !g_inner_hit)
   {
      if(g_trade_dir > 0)      g_lock_long  = true;
      else if(g_trade_dir < 0) g_lock_short = true;
   }

   ClearActiveTradeState();
}

//+------------------------------------------------------------------+
//| Load parameters from EA inputs                                   |
//+------------------------------------------------------------------+
void LoadParams(V11_Params &p)
{
   p.SetDefaults();
   p.mrc_len    = mrc_len;
   p.mult_in    = mult_in;
   p.mult_out   = mult_out;
   p.need_band  = need_band;
   p.touch_win  = touch_win;
   p.df_len     = df_len;
   p.df_tol     = df_tol;
   p.norm_len   = norm_len;
   p.pct_cut    = pct_cut;
   p.atr_len    = atr_len;
   p.sl_atr     = sl_atr;
   p.s2_bars    = s2_bars;
   p.s2_buf     = s2_buf;
   p.slope_bars = slope_bars;
   p.exit_mode  = exit_mode;
   p.stop_mode  = stop_mode;
}

//+------------------------------------------------------------------+
//| Copy N closed H1 bars in series order ([0] = newest closed)      |
//+------------------------------------------------------------------+
bool CopyClosedH1Bars(int count, double &open[], double &high[], double &low[], double &close[])
{
   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(_Symbol, PERIOD_H1, 1, count, rates);
   if(copied < count)
      return false;

   ArrayResize(open, copied);  ArraySetAsSeries(open, true);
   ArrayResize(high, copied);  ArraySetAsSeries(high, true);
   ArrayResize(low, copied);   ArraySetAsSeries(low, true);
   ArrayResize(close, copied); ArraySetAsSeries(close, true);

   for(int i = 0; i < copied; i++)
   {
      open[i]  = rates[i].open;
      high[i]  = rates[i].high;
      low[i]   = rates[i].low;
      close[i] = rates[i].close;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Initialize or rebuild incremental indicator state from history   |
//+------------------------------------------------------------------+
bool InitIndicatorsFromHistory(V11_BarSnapshot &latest_snap)
{
   int min_warm   = V11_MinWarmupBars(g_params);
   int avail      = iBars(_Symbol, PERIOD_H1) - 1;
   int copy_count = MathMin(V11_INIT_BARS, avail);
   if(copy_count <= min_warm + 10)
   {
      PrintFormat("V11_EA: Insufficient H1 history (%d bars available, need > %d)", avail, min_warm + 10);
      return false;
   }

   double o[], h[], l[], c[];
   if(!CopyClosedH1Bars(copy_count, o, h, l, c))
      return false;

   if(!V11_InitIncremental(h, l, c, copy_count, g_params, g_inc, latest_snap))
   {
      Print("V11_EA: V11_InitIncremental failed.");
      return false;
   }

   if(copy_count < 3000)
      PrintFormat("V11_EA: Warning - warmed up on %d closed H1 bars (< 3000).", copy_count);

   return true;
}

//+------------------------------------------------------------------+
//| Helper: move stop to breakeven (entry_px) or arm if price below |
//+------------------------------------------------------------------+
void TryMoveStopToBreakeven(ulong ticket, double bid, double ask, double cur_tp, double stops_dist)
{
   double be_sl = NormalizeDouble(g_entry_px, _Digits);
   bool valid = (g_trade_dir > 0) ? (bid - be_sl >= stops_dist) : (be_sl - ask >= stops_dist);
   if(!valid)
   {
      g_be_armed = true;
      return;
   }

   uint rc = 0;
   if(V11_ModifySLTP(ticket, be_sl, cur_tp, rc))
   {
      g_be_active = true;
      g_be_armed  = false;
   }
   else if(rc == TRADE_RETCODE_MARKET_CLOSED)
   {
      g_retry_after_time = TimeCurrent() + 60;
      g_be_armed = true;
   }
   else
   {
      g_be_armed = true;
   }
}

//+------------------------------------------------------------------+
//| Execute pending entry at t+1 open                                |
//+------------------------------------------------------------------+
bool ExecutePendingEntry(datetime cur_bar_time)
{
   if(g_pend_dir == 0)
      return false;

   if(cur_bar_time != g_pend_bar_time)
   {
      g_pend_dir = 0;
      return false;
   }

   double ask        = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid        = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double stops_dist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;

   double sl_norm = NormalizeDouble(g_pend_sl, _Digits);
   double raw_tp  = (exit_mode == EXIT_INNER_FULL) ? g_pend_inner : g_pend_mean;
   double tp_norm = NormalizeDouble(raw_tp, _Digits);

   // Ensure SL is on valid side of market
   if((g_pend_dir > 0 && sl_norm >= bid - stops_dist) ||
      (g_pend_dir < 0 && sl_norm <= ask + stops_dist))
   {
      PrintFormat("V11_EA: SKIPPED %s entry - market (bid=%.5f/ask=%.5f) already at/past SL %.5f",
                  (g_pend_dir > 0 ? "BUY" : "SELL"), bid, ask, sl_norm);
      g_pend_dir = 0;
      return false;
   }

   // Set broker TP if valid distance, else use tick fallback
   double broker_tp = tp_norm;
   bool   tp_fb     = false;
   if((g_pend_dir > 0 && tp_norm < ask + stops_dist) ||
      (g_pend_dir < 0 && tp_norm > bid - stops_dist))
   {
      broker_tp = 0.0;
      tp_fb     = true;
   }

   double lot = NormalizeLot(fixed_lot);
   ENUM_ORDER_TYPE otype = (g_pend_dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double req_px = (g_pend_dir > 0) ? ask : bid;

   MqlTradeRequest req;
   MqlTradeResult  res;
   ZeroMemory(req);
   req.action       = TRADE_ACTION_DEAL;
   req.symbol       = _Symbol;
   req.volume       = lot;
   req.type         = otype;
   req.price        = req_px;
   req.sl           = sl_norm;
   req.tp           = broker_tp;
   req.deviation    = (ulong)MathMax(0, slippage_points);
   req.magic        = magic;
   req.comment      = (g_pend_dir > 0) ? "V11_L" : "V11_S";
   req.type_filling = g_filling_mode;

   uint rc = 0;
   if(!SendOrderChecked(req, res, rc, "Open"))
   {
      if(rc == TRADE_RETCODE_MARKET_CLOSED)
      {
         g_retry_after_time = TimeCurrent() + 60;
         return false;
      }
      g_pend_dir = 0;
      return false;
   }

   ulong pos_ticket = 0; long pos_id = 0; ENUM_POSITION_TYPE pos_type = POSITION_TYPE_BUY;
   double p_sl = 0.0, p_tp = 0.0, p_open = 0.0, p_vol = 0.0;
   if(!FindOpenPosition(pos_ticket, pos_id, pos_type, p_sl, p_tp, p_open, p_vol))
   {
      // Edge case: position filled and closed immediately
      g_pend_dir = 0;
      return false;
   }

   g_trade_active       = true;
   g_ticket             = pos_ticket;
   g_pos_id             = pos_id;
   g_trade_dir          = g_pend_dir;
   g_entry_time         = TimeCurrent();
   g_entry_px           = p_open;
   g_init_sl            = sl_norm;
   g_init_tp            = tp_norm;
   g_entry_lot          = p_vol;
   g_init_stop_dist     = MathAbs(p_open - sl_norm);
   g_init_risk_usd      = CalcInitialRiskUSD(g_trade_dir, p_vol, p_open, sl_norm);
   g_slope_atr          = g_pend_slope_atr;
   g_beyond_outer       = g_pend_beyond_outer;
   g_cur_inner          = g_pend_inner;
   g_cur_mean           = g_pend_mean;
   g_mae_r              = 0.0;
   g_mfe_r              = 0.0;
   g_bars_held          = 0;
   g_inner_hit          = false;
   g_be_active          = false;
   g_be_armed           = false;
   g_partial_px         = 0.0;
   g_tp_sync_needed     = false;
   g_tp_fallback_active = tp_fb;

   g_pend_dir = 0;
   return true;
}

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   LoadParams(g_params);
   ConfigureFillingMode();
   ClearActiveTradeState();
   ArrayResize(g_trades, 0);
   g_trade_count    = 0;
   g_pend_dir       = 0;
   g_lock_long      = false;
   g_lock_short     = false;
   g_locked_signals = 0;

   V11_BarSnapshot init_snap;
   if(!InitIndicatorsFromHistory(init_snap))
      return INIT_FAILED;

   g_last_bar_time = iTime(_Symbol, PERIOD_H1, 0);
   PrintFormat("V11_EA: Started on %s H1 | Mode=%s/%s | Lock=%s | Lot=%.2f | ExtraCommRT=$%.2f/lot",
               _Symbol, ExitModeCode(), StopModeCode(), (lock_after_loss ? "ON" : "OFF"), fixed_lot, extra_comm_per_lot_rt);
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert tick handler                                              |
//+------------------------------------------------------------------+
void OnTick()
{
   datetime cur_bar_time = iTime(_Symbol, PERIOD_H1, 0);
   if(cur_bar_time == 0)
      return;

   // 1. Check active position closure & tick-level MAE/MFE + Mode B/C inner-band triggers
   if(g_trade_active)
   {
      ulong ticket = 0; long pos_id = 0; ENUM_POSITION_TYPE pos_type = POSITION_TYPE_BUY;
      double cur_sl = 0.0, cur_tp = 0.0, open_px = 0.0, cur_vol = 0.0;
      if(!FindOpenPosition(ticket, pos_id, pos_type, cur_sl, cur_tp, open_px, cur_vol))
      {
         FinalizeClosedTrade("");
      }
      else
      {
         g_ticket = ticket;
         double bid        = SymbolInfoDouble(_Symbol, SYMBOL_BID);
         double ask        = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         double exit_mkt   = (g_trade_dir > 0) ? bid : ask;
         double stops_dist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;

         UpdateExcursion(exit_mkt);

         if(IsTradeSessionOpen() && TimeCurrent() >= g_retry_after_time)
         {
            // Mode B / Mode C: trigger at inner band on real ticks
            if(!g_inner_hit && (exit_mode == EXIT_HALF_BE || exit_mode == EXIT_BE_ONLY))
            {
               bool hit_inner = (g_trade_dir > 0) ? (bid >= g_cur_inner) : (ask <= g_cur_inner);
               if(hit_inner)
               {
                  if(exit_mode == EXIT_HALF_BE)
                  {
                     double half_lot = NormalizeLot(cur_vol / 2.0);
                     if(half_lot > 0.0 && half_lot < cur_vol)
                     {
                        double part_px = 0.0;
                        uint rc = 0;
                        if(V11_CloseVolume(ticket, pos_type, half_lot, part_px, rc))
                        {
                           g_inner_hit  = true;
                           g_partial_px = part_px;
                           // Re-fetch remaining position and move SL to breakeven
                           if(FindOpenPosition(ticket, pos_id, pos_type, cur_sl, cur_tp, open_px, cur_vol))
                           {
                              g_ticket = ticket;
                              TryMoveStopToBreakeven(ticket, bid, ask, cur_tp, stops_dist);
                           }
                           else
                           {
                              FinalizeClosedTrade("mean");
                           }
                        }
                        else if(rc == TRADE_RETCODE_MARKET_CLOSED)
                        {
                           g_retry_after_time = TimeCurrent() + 60;
                        }
                     }
                     else
                     {
                        // Fallback if lot cannot be split
                        g_inner_hit = true;
                        TryMoveStopToBreakeven(ticket, bid, ask, cur_tp, stops_dist);
                     }
                  }
                  else // EXIT_BE_ONLY
                  {
                     g_inner_hit = true;
                     TryMoveStopToBreakeven(ticket, bid, ask, cur_tp, stops_dist);
                  }
               }
            }

            if(g_trade_active && g_be_armed && !g_be_active)
            {
               if(FindOpenPosition(ticket, pos_id, pos_type, cur_sl, cur_tp, open_px, cur_vol))
                  TryMoveStopToBreakeven(ticket, bid, ask, cur_tp, stops_dist);
            }

            // Fallback tick TP check when broker TP couldn't be placed due to stops_level
            if(g_trade_active && g_tp_fallback_active)
            {
               double tgt = (exit_mode == EXIT_INNER_FULL) ? g_cur_inner : g_cur_mean;
               bool hit_tp = (g_trade_dir > 0) ? (bid >= tgt) : (ask <= tgt);
               if(hit_tp && FindOpenPosition(ticket, pos_id, pos_type, cur_sl, cur_tp, open_px, cur_vol))
               {
                  double close_px = 0.0;
                  uint rc = 0;
                  if(V11_CloseVolume(ticket, pos_type, cur_vol, close_px, rc))
                     FinalizeClosedTrade((exit_mode == EXIT_INNER_FULL) ? "inner" : "mean");
                  else if(rc == TRADE_RETCODE_MARKET_CLOSED)
                     g_retry_after_time = TimeCurrent() + 60;
               }
            }
         }
      }
   }

   // 2. Closed H1 bar evaluation (strictly once per new bar)
   if(cur_bar_time != g_last_bar_time)
   {
      int bar_shift = (g_last_bar_time > 0) ? iBarShift(_Symbol, PERIOD_H1, g_last_bar_time) : 1;
      V11_BarSnapshot snap;

      if(bar_shift > 1)
      {
         if(!InitIndicatorsFromHistory(snap))
            return;
      }
      else
      {
         int slice_cnt = 2 * g_params.df_len + 10;
         double o[], h[], l[], c[];
         if(!CopyClosedH1Bars(slice_cnt, o, h, l, c))
            return;
         if(!V11_StepIncremental(h, l, c, slice_cnt, g_params, g_inc, snap))
            return;
      }

      g_last_bar_time = cur_bar_time;

      // Clear directional re-entry locks whenever a closed bar touches mean_line
      if(snap.valid && snap.low_px <= snap.mean_line && snap.mean_line <= snap.high_px)
      {
         g_lock_long  = false;
         g_lock_short = false;
      }

      if(g_trade_active)
      {
         g_bars_held++;
         g_cur_inner      = (g_trade_dir > 0) ? snap.lo_inner : snap.up_inner;
         g_cur_mean       = snap.mean_line;
         g_tp_sync_needed = true;
      }
      else if(snap.valid)
      {
         bool go_long  = (snap.raw_dir == 1)  && (snap.close_px < snap.lo_inner);
         bool go_short = (snap.raw_dir == -1) && (snap.close_px > snap.up_inner);

         if(lock_after_loss)
         {
            if(go_long && g_lock_long)
            {
               g_locked_signals++;
               go_long = false;
            }
            if(go_short && g_lock_short)
            {
               g_locked_signals++;
               go_short = false;
            }
         }

         if(go_long || go_short)
         {
            int dir = go_long ? 1 : -1;
            int sl_slice = MathMax(g_params.s2_bars + 2, 10);
            double o[], h[], l[], c[];
            if(CopyClosedH1Bars(sl_slice, o, h, l, c))
            {
               double init_sl = V11_CalcInitialStop(dir, 0, h, l, c, snap.atr, snap.lo_outer, snap.up_outer, g_params);
               if(init_sl != EMPTY_VALUE)
               {
                  g_pend_dir          = dir;
                  g_pend_bar_time     = cur_bar_time;
                  g_pend_sl           = init_sl;
                  g_pend_inner        = go_long ? snap.lo_inner : snap.up_inner;
                  g_pend_mean         = snap.mean_line;
                  g_pend_slope_atr    = snap.slope_atr;
                  g_pend_beyond_outer = go_long ? (snap.close_px < snap.lo_outer) : (snap.close_px > snap.up_outer);
               }
            }
         }
      }
   }

   // 3. Execute pending entry or sync moving target TP when session is open
   if(!IsTradeSessionOpen() || TimeCurrent() < g_retry_after_time)
      return;

   bool opened_this_tick = false;
   if(g_pend_dir != 0)
      opened_this_tick = ExecutePendingEntry(cur_bar_time);

   if(g_trade_active && g_tp_sync_needed && !opened_this_tick)
   {
      ulong ticket = 0; long pos_id = 0; ENUM_POSITION_TYPE pos_type = POSITION_TYPE_BUY;
      double cur_sl = 0.0, cur_tp = 0.0, open_px = 0.0, cur_vol = 0.0;
      if(FindOpenPosition(ticket, pos_id, pos_type, cur_sl, cur_tp, open_px, cur_vol))
      {
         double bid        = SymbolInfoDouble(_Symbol, SYMBOL_BID);
         double ask        = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         double stops_dist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
         double tgt_raw    = (exit_mode == EXIT_INNER_FULL) ? g_cur_inner : g_cur_mean;
         double new_tp     = NormalizeDouble(tgt_raw, _Digits);

         // If bar open already crossed moving target, close immediately
         bool crossed_tp = (g_trade_dir > 0 && bid >= tgt_raw) || (g_trade_dir < 0 && ask <= tgt_raw);
         if(crossed_tp)
         {
            double close_px = 0.0;
            uint rc = 0;
            if(V11_CloseVolume(ticket, pos_type, cur_vol, close_px, rc))
            {
               FinalizeClosedTrade((exit_mode == EXIT_INNER_FULL) ? "inner" : "mean");
               g_tp_sync_needed = false;
            }
            else if(rc == TRADE_RETCODE_MARKET_CLOSED)
            {
               g_retry_after_time = TimeCurrent() + 60;
            }
         }
         else
         {
            bool tp_valid = (g_trade_dir > 0) ? (new_tp - ask >= stops_dist) : (bid - new_tp >= stops_dist);
            if(tp_valid)
            {
               g_tp_fallback_active = false;
               if(MathAbs(new_tp - cur_tp) >= _Point * 0.5)
               {
                  uint rc = 0;
                  if(V11_ModifySLTP(ticket, cur_sl, new_tp, rc))
                     g_tp_sync_needed = false;
                  else if(rc == TRADE_RETCODE_MARKET_CLOSED)
                     g_retry_after_time = TimeCurrent() + 60;
                  else
                     g_tp_sync_needed = false;
               }
               else
               {
                  g_tp_sync_needed = false;
               }
            }
            else
            {
               g_tp_fallback_active = true;
               g_tp_sync_needed     = false;
            }
         }
      }
      else
      {
         FinalizeClosedTrade("");
      }
   }
}

//+------------------------------------------------------------------+
//| Deinit: finalize EOD position and export trade-list CSV          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(g_trade_active)
      FinalizeClosedTrade("");

   if(!MQLInfoInteger(MQL_TESTER) || MQLInfoInteger(MQL_OPTIMIZATION))
      return;

   string fname = out_csv_name;
   if(fname == "")
      fname = StringFormat("V11_%s_%s_%s%s.csv", _Symbol, ExitModeCode(), StopModeCode(),
                           (lock_after_loss ? "_LOCK" : ""));

   int fh = FileOpen(fname, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE)
   {
      PrintFormat("V11_EA: Failed to open output CSV '%s' (err=%d)", fname, GetLastError());
      return;
   }

   FileWriteString(fh, "trade_no,symbol,exit_mode,stop_mode,dir,entry_time,exit_time,entry_px,exit_px,init_sl,init_tp,lot,init_risk_usd,gross_profit,broker_comm,applied_comm,swap,net_profit,r_mult,slope_atr,beyond_outer,mae_r,mfe_r,bars_held,exit_reason,partial_hit,partial_px\r\n");

   double total_r = 0.0;
   for(int i = 0; i < g_trade_count; i++)
   {
      V11_TradeRecord tr = g_trades[i];
      total_r += tr.r_mult;
      string row = StringFormat(
         "%d,%s,%s,%s,%s,%s,%s,%.5f,%.5f,%.5f,%.5f,%.2f,%.4f,%.2f,%.2f,%.2f,%.2f,%.2f,%.4f,%.4f,%s,%.4f,%.4f,%d,%s,%s,%.5f\r\n",
         tr.trade_no, _Symbol, ExitModeCode(), StopModeCode(), tr.dir_str,
         TimeToString(tr.entry_time, TIME_DATE | TIME_MINUTES),
         TimeToString(tr.exit_time,  TIME_DATE | TIME_MINUTES),
         tr.entry_px, tr.exit_px, tr.init_sl, tr.init_tp, tr.lot, tr.init_risk_usd,
         tr.gross_profit, tr.broker_comm, tr.applied_comm, tr.swap, tr.net_profit,
         tr.r_mult, tr.slope_atr, (tr.beyond_outer ? "yes" : "no"),
         tr.mae_r, tr.mfe_r, tr.bars_held, tr.exit_reason,
         (tr.partial_hit ? "yes" : "no"), tr.partial_px);
      FileWriteString(fh, row);
   }
   FileClose(fh);

   string mname = fname + ".meta";
   int mfh = FileOpen(mname, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(mfh != INVALID_HANDLE)
   {
      FileWriteString(mfh, "symbol,exit_mode,stop_mode,lock_after_loss,trades,locked_signals,total_r\r\n");
      FileWriteString(mfh, StringFormat("%s,%s,%s,%s,%d,%d,%.4f\r\n",
         _Symbol, ExitModeCode(), StopModeCode(), (lock_after_loss ? "true" : "false"),
         g_trade_count, g_locked_signals, total_r));
      FileClose(mfh);
   }

   PrintFormat("V11_EA: Exported %d trades to Common\\Files\\%s (Lock=%s | LockedSignals=%d | TotalR=%.2f)",
               g_trade_count, fname, (lock_after_loss ? "ON" : "OFF"), g_locked_signals, total_r);
}
//+------------------------------------------------------------------+
