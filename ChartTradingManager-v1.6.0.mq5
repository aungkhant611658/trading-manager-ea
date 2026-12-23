#property version "1.60"
#property strict

#include <Trade/Trade.mqh>

input ulong MagicNumber = 26121301;
input ulong DeviationPoints = 10;

input group "Appearance"
input bool AutoFitBoard = true; // Auto fit board
input int BoardScale = 100;     // Board scale (%) / Auto maximum (50-150)

const int PANEL_TOP = 26;
const int MIN_SCALE = 50;
const int MAX_SCALE = 150;
const string UI = "CTM.";
const int PLAN_VERSION = 1;
const int MAX_TARGETS = 4;
const int PANEL_HEADER_HEIGHT = 96;
const int BODY_TOP = PANEL_TOP + PANEL_HEADER_HEIGHT;
const string RELEASE_VERSION = "v1.6.0";
const int TARGET_ROWS_TOP = BODY_TOP + 416;
const int TARGET_ROW_HEIGHT = 56;
const int RISK_SUMMARY_HEIGHT = 90;
const int ORDER_ACTION_HEIGHT = 42;
const string LOSS_UNAVAILABLE = "Unavailable";
const color PANEL = C'19,26,38';
const color FIELD = C'35,46,64';
const color DIVIDER = C'51,65,86';
const color PALE = C'237,243,250';
const color MUTED = C'167,184,205';
const color BUY_COLOR = C'24,73,64';
const color SELL_COLOR = C'92,45,59';
const color ACTION_COLOR = C'43,87,169';
const color TARGET_COLOR = C'91,211,164';
const color STOP_COLOR = C'245,120,128';
const color ENTRY_COLOR = C'106,180,249';
const color WARNING_COLOR = C'255,197,111';
const string PROFIT_TOOLTIP =
   "Estimated profit on the volume closed at each TP, before commission and swap.";

struct TradePlan
{
   int version;
   int count;
   int side;
   int next_target;
   int triggered;
   ulong position_id;
   double initial_volume;
   double target[4];
   double allocation[4];
};

struct PanelControl
{
   string key;
   bool visible;
   bool header;
   int x, y, width, height, font;
};

struct TradeSizing
{
   double budget;
   double volume;
   double excess;
   bool over_budget;
   bool invalid_ratio;
   string error;
};

CTrade trade;
TradePlan plan;
PanelControl panel_controls[];
bool panel_collapsed = false;
bool auto_fit;
int manual_scale;
int board_scale = 100;
string board_file;
bool board_ready = false;
ulong reset_until = 0;
int state_file = INVALID_HANDLE;
bool cash_mode = false;
bool breakeven = false;
bool fixed_ratio = false;
bool preview = false;
int target_count = 1;
int selected = -1;
datetime submitted_at = 0;
ulong next_attempt = 0;
string currency;

ENUM_ORDER_TYPE order_types[6] =
{
   ORDER_TYPE_BUY, ORDER_TYPE_SELL, ORDER_TYPE_BUY_LIMIT,
   ORDER_TYPE_SELL_LIMIT, ORDER_TYPE_BUY_STOP, ORDER_TYPE_SELL_STOP
};

string order_names[6] =
{
   "Buy Market", "Sell Market", "Buy Limit", "Sell Limit", "Buy Stop", "Sell Stop"
};

bool IsBuy(const int choice) { return choice % 2 == 0; }
bool IsMarket(const int choice) { return choice < 2; }

double PriceStep()
{
   return SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
}

double VolumeStep()
{
   return SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
}

double MinVolume()
{
   return SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
}

double SnapPrice(const double price)
{
   return NormalizeDouble(MathRound(price / PriceStep()) * PriceStep(), _Digits);
}

double FloorVolume(const double volume)
{
   const double step = VolumeStep();
   return NormalizeDouble(MathFloor(volume / step + 1e-8) * step, 8);
}

string Name(const string key) { return UI + key; }
string TargetKey(const int index) { return "TP" + (string)(index + 1); }
string TargetLine(const int index) { return "line." + TargetKey(index); }

string Money(const double amount)
{
   return DoubleToString(amount, 2) + " " + currency;
}

void UpdatePlaceButton(const bool ready, const string detail)
{
   const color background = ready ? ACTION_COLOR : FIELD;
   ObjectSetInteger(0, Name("place"), OBJPROP_BGCOLOR, background);
   ObjectSetInteger(0, Name("place"), OBJPROP_BORDER_COLOR, ready ? ACTION_COLOR : DIVIDER);
   ObjectSetInteger(0, Name("place"), OBJPROP_COLOR, ready ? PALE : MUTED);
   ObjectSetString(0, Name("place"), OBJPROP_TOOLTIP, detail);
}

void SetText(const string key, const string value)
{
   if(ObjectGetString(0, Name(key), OBJPROP_TEXT) != value)
      ObjectSetString(0, Name(key), OBJPROP_TEXT, value);
}

string ReadText(const string key)
{
   return ObjectGetString(0, Name(key), OBJPROP_TEXT);
}

void SetObjectVisibility(const string key, const bool visible)
{
   const string object = Name(key);
   const long visibility = visible ? OBJ_ALL_PERIODS : OBJ_NO_PERIODS;
   if(ObjectGetInteger(0, object, OBJPROP_TIMEFRAMES) != visibility)
      ObjectSetInteger(0, object, OBJPROP_TIMEFRAMES, visibility);
}

void SetVisible(const string key, const bool visible)
{
   for(int i = 0; i < ArraySize(panel_controls); ++i)
   {
      if(panel_controls[i].key == key)
      {
         panel_controls[i].visible = visible;
         SetObjectVisibility(key, visible && (!panel_collapsed || panel_controls[i].header));
         return;
      }
   }
   SetObjectVisibility(key, visible);
}

void SetLabel(const string key, const string caption)
{
   if(caption != "")
      SetText(key, caption);
   SetVisible(key, caption != "");
}

void Status(const string message, const color ink = C'237,243,250')
{
   string remaining = message;
   const int line_limit = 37;
   for(int row = 0; row < 3; ++row)
   {
      string line = remaining;
      remaining = "";
      if(StringLen(line) > line_limit)
      {
         if(row == 2)
            line = StringSubstr(line, 0, line_limit - 3) + "...";
         else
         {
            int split = line_limit;
            while(split > 0 && StringGetCharacter(line, split) != ' ')
               --split;
            if(split == 0)
               split = line_limit;
            remaining = StringSubstr(line, split);
            StringTrimLeft(remaining);
            line = StringSubstr(line, 0, split);
         }
      }
      const string key = "status." + (string)row;
      ObjectSetInteger(0, Name(key), OBJPROP_COLOR, ink);
      ObjectSetString(0, Name(key), OBJPROP_TOOLTIP, message);
      SetLabel(key, line);
   }
   ChartRedraw();
}

void AddControl(const string key, const ENUM_OBJECT type,
                const int x, const int y, const int width, const int height,
                const string caption, const color ink, const color background = C'35,46,64')
{
   const string object = Name(key);
   if(ObjectFind(0, object) < 0)
      ObjectCreate(0, object, type, 0, 0, 0);
   ObjectSetInteger(0, object, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, object, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, object, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, object, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, object, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, object, OBJPROP_ZORDER, type == OBJ_RECTANGLE_LABEL ? 0 : 10);

   if(type != OBJ_LABEL)
   {
      ObjectSetInteger(0, object, OBJPROP_XSIZE, width);
      ObjectSetInteger(0, object, OBJPROP_YSIZE, height);
      ObjectSetInteger(0, object, OBJPROP_BGCOLOR, background);
      if(type == OBJ_RECTANGLE_LABEL)
      {
         ObjectSetInteger(0, object, OBJPROP_BORDER_TYPE, BORDER_FLAT);
         ObjectSetInteger(0, object, OBJPROP_COLOR, ink);
      }
      else
         ObjectSetInteger(0, object, OBJPROP_BORDER_COLOR,
                          type == OBJ_EDIT ? DIVIDER : background);
   }
   if(type != OBJ_RECTANGLE_LABEL)
   {
      ObjectSetInteger(0, object, OBJPROP_COLOR, ink);
      ObjectSetString(0, object, OBJPROP_FONT, "Arial");
      ObjectSetInteger(0, object, OBJPROP_FONTSIZE, key == "title" ? 12 : 9);
      if(type == OBJ_LABEL)
         SetLabel(key, caption);
      else
         SetText(key, caption);
   }
   if(type == OBJ_EDIT)
      ObjectSetInteger(0, object, OBJPROP_ALIGN, ALIGN_CENTER);

   if(StringFind(key, "tag.") != 0)
   {
      const int index = ArraySize(panel_controls);
      ArrayResize(panel_controls, index + 1, 48);
      panel_controls[index].key = key;
      panel_controls[index].header = key == "panel" || key == "title" || key == "version" ||
                                     StringFind(key, "panel.") == 0;
      panel_controls[index].x = x;
      panel_controls[index].y = y;
      panel_controls[index].width = width;
      panel_controls[index].height = height;
      panel_controls[index].font = type == OBJ_RECTANGLE_LABEL ? 0 :
                                   key == "title" ? 12 : key == "panel.toggle" ? 13 :
                                   key == "loss" ? 11 : 9;
      panel_controls[index].visible = type != OBJ_LABEL || caption != "";
   }
}

void BuildPanel()
{
   const int left = 42;
   const int right = 302;
   const int column = 240;
   const int area = right + column - left;
   const int panel_top = PANEL_TOP;
   const int zoom_y = BODY_TOP - 36;
   panel_collapsed = false;
   ArrayFree(panel_controls);
   AddControl("panel", OBJ_RECTANGLE_LABEL, 16, panel_top, 552, PANEL_HEADER_HEIGHT, "", DIVIDER, PANEL);
   AddControl("title", OBJ_LABEL, left, panel_top + 16, 0, 0, "Chart Trading Manager", PALE);
   ObjectSetInteger(0, Name("title"), OBJPROP_ANCHOR, ANCHOR_LEFT);
   AddControl("version", OBJ_LABEL, right + column - 58, panel_top + 16, 0, 0, RELEASE_VERSION, MUTED);
   ObjectSetInteger(0, Name("version"), OBJPROP_ANCHOR, ANCHOR_RIGHT);
   AddControl("panel.toggle", OBJ_BUTTON, right + column - 42, zoom_y - 40 - 12,
              42, 40, "−", PALE);
   AddControl("panel.less", OBJ_BUTTON, left, zoom_y, 50, 28, "−", PALE);
   AddControl("panel.scale", OBJ_LABEL, left + 104, zoom_y + 14, 0, 0, "100%", PALE);
   ObjectSetInteger(0, Name("panel.scale"), OBJPROP_ANCHOR, ANCHOR_CENTER);
   AddControl("panel.more", OBJ_BUTTON, left + 158, zoom_y, 50, 28, "+", PALE);
   AddControl("panel.auto", OBJ_BUTTON, right, zoom_y, 120, 28, "Auto", PALE);
   ObjectSetString(0, Name("panel.auto"), OBJPROP_TOOLTIP, "Toggle automatic fit to chart");
   ObjectSetString(0, Name("panel.less"), OBJPROP_TOOLTIP, "Decrease board size by 5%");
   ObjectSetString(0, Name("panel.more"), OBJPROP_TOOLTIP, "Increase board size by 5%");
   ObjectSetInteger(0, Name("panel.toggle"), OBJPROP_BORDER_COLOR, DIVIDER);
   ObjectSetString(0, Name("panel.toggle"), OBJPROP_TOOLTIP, "Collapse Trading Manager");
   AddControl("panel.reset", OBJ_BUTTON, right + 126, zoom_y, 114, 28, "Reset", MUTED);
   ObjectSetString(0, Name("panel.reset"), OBJPROP_TOOLTIP, "Reset board settings and clear preview. Click twice to confirm.");
   AddControl("rule.risk", OBJ_RECTANGLE_LABEL, left, BODY_TOP + 1, area, 1, "", DIVIDER, DIVIDER);
   AddControl("mode.label", OBJ_LABEL, left, BODY_TOP + 11, 0, 0, "Risk mode", MUTED);
   AddControl("risk.label", OBJ_LABEL, right, BODY_TOP + 11, 0, 0, "Risk limit", MUTED);
   AddControl("mode", OBJ_BUTTON, left, BODY_TOP + 38, column, 34, "%", PALE);
   AddControl("risk", OBJ_EDIT, right, BODY_TOP + 38, column, 34, "1.00", PALE);
   AddControl("be", OBJ_BUTTON, left, BODY_TOP + 85, column, 34, "Breakeven Off", PALE);
   AddControl("targets", OBJ_BUTTON, right, BODY_TOP + 85, column, 34, "1 target", MUTED);

   AddControl("order.label", OBJ_LABEL, left, BODY_TOP + 140, 0, 0, "Order type", PALE);
   AddControl("lot", OBJ_LABEL, right + column, BODY_TOP + 140, 0, 0, "Lot Size  —", MUTED);
   ObjectSetInteger(0, Name("lot"), OBJPROP_ANCHOR, ANCHOR_RIGHT_UPPER);
   for(int i = 0; i < 6; ++i)
      AddControl("order." + (string)i, OBJ_BUTTON, IsBuy(i) ? left : right,
                 BODY_TOP + 172 + (i / 2) * 48, column, 36, order_names[i], PALE,
                 IsBuy(i) ? BUY_COLOR : SELL_COLOR);

   AddControl("rule.targets", OBJ_RECTANGLE_LABEL, left, BODY_TOP + 324, area, 1, "", DIVIDER, DIVIDER);
   AddControl("fix.ratio", OBJ_BUTTON, left, BODY_TOP + 337, column, 34, "Fix TP/SL ratio Off", PALE);
   ObjectSetString(0, Name("fix.ratio"), OBJPROP_TOOLTIP,
                   "Lock each TP to its R multiple of the entry-to-SL distance.");
   AddControl("total", OBJ_LABEL, right + column, BODY_TOP + 343, 0, 0, "100.00% allocated", TARGET_COLOR);
   ObjectSetInteger(0, Name("total"), OBJPROP_ANCHOR, ANCHOR_RIGHT_UPPER);

   const int target_x = left + 12;
   const int share_x = left + 112;
   const int ratio_x = left + 248;
   const int amount_x = right + column - 16;
   AddControl("target.heading", OBJ_LABEL, target_x, BODY_TOP + 382, 0, 0, "Target", MUTED);
   AddControl("share.heading", OBJ_LABEL, share_x, BODY_TOP + 382, 0, 0, "Close %", MUTED);
   AddControl("ratio.heading", OBJ_LABEL, ratio_x, BODY_TOP + 382, 0, 0, "R:R", MUTED);
   AddControl("profit.heading", OBJ_LABEL, amount_x, BODY_TOP + 382, 0, 0, "Est. profit", MUTED);
   ObjectSetInteger(0, Name("profit.heading"), OBJPROP_ANCHOR, ANCHOR_RIGHT_UPPER);
   ObjectSetString(0, Name("profit.heading"), OBJPROP_TOOLTIP, PROFIT_TOOLTIP);
   for(int i = 0; i < MAX_TARGETS; ++i)
   {
      const int y = TARGET_ROWS_TOP + i * TARGET_ROW_HEIGHT;
      const int center_y = y + TARGET_ROW_HEIGHT / 2;
      const string target = TargetKey(i);
      AddControl("label." + target, OBJ_LABEL, target_x, center_y, 0, 0, target, PALE);
      ObjectSetInteger(0, Name("label." + target), OBJPROP_ANCHOR, ANCHOR_LEFT);
      AddControl("share." + target, OBJ_EDIT, share_x, center_y - 17, 104, 34, i == 0 ? "100" : "0", PALE);
      AddControl("multiple." + target, OBJ_EDIT, ratio_x - 16, center_y - 17, 86, 34,
                 DoubleToString(5 + i, 2), TARGET_COLOR);
      ObjectSetString(0, Name("multiple." + target), OBJPROP_TOOLTIP,
                      target + " reward multiple (5 = 1:5). Use increasing values.");
      AddControl("ratio." + target, OBJ_LABEL, ratio_x, center_y, 0, 0, "—", MUTED);
      ObjectSetInteger(0, Name("ratio." + target), OBJPROP_ANCHOR, ANCHOR_LEFT);
      AddControl("profit." + target, OBJ_LABEL, amount_x, center_y, 0, 0, "—", TARGET_COLOR);
      ObjectSetInteger(0, Name("profit." + target), OBJPROP_ANCHOR, ANCHOR_RIGHT);
   }
   AddControl("risk.summary", OBJ_RECTANGLE_LABEL, left, 0, area, RISK_SUMMARY_HEIGHT, "", DIVIDER, FIELD);
   AddControl("loss.label", OBJ_LABEL, left + 16, 0, 0, 0, "Est. stop loss", PALE);
   AddControl("budget.label", OBJ_LABEL, left + 16, 0, 0, 0, "Risk budget", MUTED);
   AddControl("budget", OBJ_LABEL, amount_x, 0, 0, 0, "—", MUTED);
   AddControl("loss", OBJ_LABEL, amount_x, 0, 0, 0, "—", MUTED);
   ObjectSetInteger(0, Name("loss.label"), OBJPROP_ANCHOR, ANCHOR_LEFT);
   ObjectSetInteger(0, Name("budget.label"), OBJPROP_ANCHOR, ANCHOR_LEFT);
   ObjectSetInteger(0, Name("loss"), OBJPROP_ANCHOR, ANCHOR_RIGHT);
   ObjectSetInteger(0, Name("budget"), OBJPROP_ANCHOR, ANCHOR_RIGHT);
   AddControl("cancel", OBJ_BUTTON, left, 0, column, ORDER_ACTION_HEIGHT, "Cancel setup", MUTED);
   AddControl("place", OBJ_BUTTON, right, 0, column, ORDER_ACTION_HEIGHT, "Place order", PALE, ACTION_COLOR);
   for(int row = 0; row < 3; ++row)
      AddControl("status." + (string)row, OBJ_LABEL, left, 0, 0, 0, "", PALE);
}

int ClampScale(const int value)
{
   return MathMax(MIN_SCALE, MathMin(MAX_SCALE, value));
}

// Store only the UI preference. Changed Inputs supersede a previous live adjustment.
int ScaleDefaults()
{
   return (AutoFitBoard ? 1000 : 0) + ClampScale(BoardScale);
}

uint TextHash(const string value)
{
   uint hash = 2166136261;
   for(int i = 0; i < StringLen(value); ++i)
   {
      hash ^= StringGetCharacter(value, i);
      hash *= 16777619;
   }
   return hash;
}

void BoardDefaults()
{
   manual_scale = ClampScale(BoardScale);
   board_scale = manual_scale;
   auto_fit = AutoFitBoard;
   cash_mode = false;
   breakeven = false;
   fixed_ratio = false;
   target_count = 1;
   reset_until = 0;
   BuildPanel();
}

// Preserve edit text exactly, including temporarily incomplete allocations.
// Existing order validation still applies when the user previews a setup.
string EncodeField(const string key)
{
   string value = ReadText(key);
   StringReplace(value, "%", "%25");
   StringReplace(value, "|", "%7C");
   return "|" + value;
}

string DecodeField(string value)
{
   StringReplace(value, "%7C", "|");
   StringReplace(value, "%25", "%");
   return value;
}

string BoardSnapshot()
{
   string data = "CTMB1|" + (string)ScaleDefaults() + "|" + (string)manual_scale +
                 "|" + (string)(int)auto_fit + "|" + (string)(int)panel_collapsed +
                 "|" + (string)(int)cash_mode + "|" + (string)(int)breakeven +
                 "|" + (string)(int)fixed_ratio + "|" + (string)target_count + EncodeField("risk");
   for(int i = 0; i < MAX_TARGETS; ++i)
      data += EncodeField("share." + TargetKey(i)) + EncodeField("multiple." + TargetKey(i));
   return data + "|" + (string)TextHash(data);
}

string ReadSnapshot(const string path)
{
   const int handle = FileOpen(path, FILE_READ | FILE_BIN | FILE_UNICODE);
   if(handle == INVALID_HANDLE)
      return "";
   const ulong bytes = FileSize(handle);
   string data = "";
   if(bytes > 0 && bytes <= 1048576 && bytes % 2 == 0)
      data = FileReadString(handle, (int)(bytes / 2));
   FileClose(handle);
   return data;
}

void SaveBoard()
{
   if(!board_ready || MQLInfoInteger(MQL_TESTER))
      return;
   // Chart teardown may have already removed edit controls.
   if(ObjectFind(0, Name("risk")) < 0)
      return;
   for(int i = 0; i < MAX_TARGETS; ++i)
      if(ObjectFind(0, Name("share." + TargetKey(i))) < 0 ||
         ObjectFind(0, Name("multiple." + TargetKey(i))) < 0)
         return;
   // Use the identity captured at initialization, even during an account change.
   const string temp = board_file + ".tmp";
   const string data = BoardSnapshot();
   ResetLastError();
   const int handle = FileOpen(temp, FILE_WRITE | FILE_BIN | FILE_UNICODE);
   if(handle != INVALID_HANDLE)
   {
      FileWriteString(handle, data);
      FileFlush(handle);
      FileClose(handle);
      if(ReadSnapshot(temp) == data && FileMove(temp, 0, board_file, FILE_REWRITE))
         return;
   }
   Print("Could not save board settings. Error ", GetLastError());
   Status("Board settings could not be saved.", STOP_COLOR);
}

bool RestoreBoard()
{
   if(MQLInfoInteger(MQL_TESTER) || !FileIsExist(board_file))
      return true;
   const string data = ReadSnapshot(board_file);
   string f[];
   if(StringSplit(data, '|', f) != 19 || f[0] != "CTMB1")
      return false;
   const int n = StringLen(data) - StringLen(f[18]) - 1;
   if(f[18] != (string)TextHash(StringSubstr(data, 0, n)))
      return false;
   for(int i = 3; i <= 7; ++i)
      if(f[i] != "0" && f[i] != "1")
         return false;
   const int count = (int)StringToInteger(f[8]);
   const int scale = (int)StringToInteger(f[2]);
   if(count < 1 || count > MAX_TARGETS || (f[6] == "0" && count != 1) || scale != ClampScale(scale))
      return false;

   if(f[1] == (string)ScaleDefaults())
   {
      manual_scale = scale;
      auto_fit = f[3] == "1";
   }
   cash_mode = f[5] == "1";
   breakeven = f[6] == "1";
   fixed_ratio = f[7] == "1";
   target_count = count;
   SetText("mode", cash_mode ? (currency == "USD" ? "$" : currency) : "%");
   SetText("risk", DecodeField(f[9]));
   for(int i = 0; i < MAX_TARGETS; ++i)
   {
      SetText("share." + TargetKey(i), DecodeField(f[10 + 2*i]));
      SetText("multiple." + TargetKey(i), DecodeField(f[11 + 2*i]));
   }
   if(f[4] == "1")
      TogglePanel();
   return true;
}

int Pixels(const int value)
{
   return (int)MathRound(value * board_scale / 100.0);
}

int FittedScale(const int bottom)
{
   if(!auto_fit)
      return manual_scale;
   const int width = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS, 0);
   const int height = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS, 0);
   if(width <= 0 || height <= 0)
      return board_scale;
   const int fit = MathMin((width - 8) * 100 / (16 + 552), (height - 8) * 100 / bottom);
   return ClampScale(MathMin(BoardScale, fit));
}

// Recalculate from original coordinates so repeated zooms never accumulate rounding errors.
void LayoutPanel(const bool chart_change = false)
{
   const int loss_y = TARGET_ROWS_TOP + target_count * TARGET_ROW_HEIGHT + 12;
   const int buttons_y = loss_y + RISK_SUMMARY_HEIGHT + 18;
   const int status_y = buttons_y + ORDER_ACTION_HEIGHT + 16;
   const int bottom = status_y + 82;
   const int scale = FittedScale(bottom);
   if(chart_change && board_scale == scale)
      return;
   board_scale = scale;
   for(int i = 0; i < ArraySize(panel_controls); ++i)
   {
      const PanelControl c = panel_controls[i];
      const string object = Name(c.key);
      int y = c.y;
      int height = c.height;
      if(c.key == "panel")
         height = panel_collapsed ? PANEL_HEADER_HEIGHT : bottom - PANEL_TOP;
      else if(c.key == "risk.summary")
         y = loss_y;
      else if(c.key == "loss.label" || c.key == "loss")
         y = loss_y + 26;
      else if(c.key == "budget.label" || c.key == "budget")
         y = loss_y + 62;
      else if(c.key == "cancel" || c.key == "place")
         y = buttons_y;
      else if(StringFind(c.key, "status.") == 0)
         y = status_y + (int)StringToInteger(StringSubstr(c.key, 7)) * 24;

      ObjectSetInteger(0, object, OBJPROP_XDISTANCE, Pixels(c.x));
      ObjectSetInteger(0, object, OBJPROP_YDISTANCE, Pixels(y));
      if(c.width > 0)
      {
         ObjectSetInteger(0, object, OBJPROP_XSIZE, Pixels(c.width));
         ObjectSetInteger(0, object, OBJPROP_YSIZE, MathMax(1, Pixels(height)));
      }
      if(c.font > 0)
         ObjectSetInteger(0, object, OBJPROP_FONTSIZE, MathMax(5, Pixels(c.font)));
   }
   SetText("panel.scale", (string)board_scale + "%");
   SetText("panel.auto", auto_fit ? "Auto On" : "Auto Off");
   ObjectSetInteger(0, Name("panel.auto"), OBJPROP_COLOR, auto_fit ? TARGET_COLOR : MUTED);
   ChartRedraw();
}

void AdjustBoard(const string key)
{
   if(key == "panel.auto")
   {
      manual_scale = board_scale;
      auto_fit = !auto_fit;
   }
   else
   {
      auto_fit = false;
      manual_scale = ClampScale(board_scale + (key == "panel.more" ? 5 : -5));
   }
   SaveBoard();
   LayoutPanel();
}

void TogglePanel()
{
   panel_collapsed = !panel_collapsed;
   for(int i = 0; i < ArraySize(panel_controls); ++i)
      if(!panel_controls[i].header)
         SetObjectVisibility(panel_controls[i].key, panel_controls[i].visible && !panel_collapsed);

   LayoutPanel();
   SetText("panel.toggle", panel_collapsed ? "+" : "−");
   ObjectSetString(0, Name("panel.toggle"), OBJPROP_TOOLTIP,
                   panel_collapsed ? "Expand Trading Manager" : "Collapse Trading Manager");
}

void UpdateAllocationControls()
{
   SetText("fix.ratio", fixed_ratio ? "Fix TP/SL ratio On" : "Fix TP/SL ratio Off");
   ObjectSetInteger(0, Name("fix.ratio"), OBJPROP_COLOR, fixed_ratio ? TARGET_COLOR : PALE);
   SetText("ratio.heading", fixed_ratio ? "TP/SL" : "R:R");
   SetText("be", breakeven ? "Breakeven On" : "Breakeven Off");
   ObjectSetInteger(0, Name("be"), OBJPROP_COLOR, breakeven ? TARGET_COLOR : PALE);
   SetText("targets", (string)target_count + (target_count == 1 ? " target" : " targets"));
   ObjectSetInteger(0, Name("targets"), OBJPROP_COLOR, breakeven ? PALE : MUTED);
   ObjectSetString(0, Name("targets"), OBJPROP_TOOLTIP, breakeven ?
                  "Click to choose 1 to 4 targets" : "Turn breakeven on for multiple targets");
   for(int i = 0; i < MAX_TARGETS; ++i)
   {
      const string target = TargetKey(i);
      const string key = "share." + target;
      const bool active = i < target_count;
      const bool enabled = breakeven && active && target_count > 1;
      SetVisible("label." + target, active);
      SetVisible(key, active);
      SetVisible("ratio." + target, active && !fixed_ratio);
      SetVisible("multiple." + target, active && fixed_ratio);
      SetVisible("profit." + target, active);
      ObjectSetInteger(0, Name(key), OBJPROP_READONLY, !enabled);
      ObjectSetInteger(0, Name(key), OBJPROP_COLOR, enabled ? PALE : MUTED);
   }
   LayoutPanel();
}

void UpdateOrderButtons()
{
   for(int i = 0; i < 6; ++i)
   {
      const string object = Name("order." + (string)i);
      const color background = IsBuy(i) ? BUY_COLOR : SELL_COLOR;
      const color border = IsBuy(i) ? TARGET_COLOR : STOP_COLOR;
      ObjectSetInteger(0, object, OBJPROP_BORDER_COLOR, i == selected ? border : background);
   }
}

void ResetAllocations()
{
   const double share = MathFloor(10000.0 / target_count) / 100.0;
   for(int i = 0; i < MAX_TARGETS; ++i)
   {
      double value = 0;
      if(i < target_count)
         value = i == target_count - 1 ? 100.0 - share * i : share;
      SetText("share." + TargetKey(i), DoubleToString(value, 2));
   }
   UpdateAllocationControls();
}

bool ReadNumber(const string key, double &value)
{
   string input_text = ReadText(key);
   StringTrimLeft(input_text);
   StringTrimRight(input_text);
   bool digit = false;
   bool decimal = false;
   for(int i = 0; i < StringLen(input_text); ++i)
   {
      const ushort ch = StringGetCharacter(input_text, i);
      if(ch >= '0' && ch <= '9')
         digit = true;
      else if(ch == '.' && !decimal)
         decimal = true;
      else
         return false;
   }
   value = StringToDouble(input_text);
   return digit && MathIsValidNumber(value);
}

bool ReadAllocations(double &values[], double &total)
{
   total = 0.0;
   bool valid = true;
   for(int i = 0; i < target_count; ++i)
   {
      values[i] = 0.0;
      if(!ReadNumber("share." + TargetKey(i), values[i]) || values[i] <= 0.0)
         valid = false;
      total += values[i];
   }
   return valid && MathAbs(total - 100.0) < 0.000001;
}

void CreateLine(const string key, const double price, const color ink,
                const bool movable, const string caption)
{
   const string object = Name(key);
   if(ObjectFind(0, object) < 0)
      ObjectCreate(0, object, OBJ_HLINE, 0, 0, price);
   ObjectSetDouble(0, object, OBJPROP_PRICE, price);
   ObjectSetInteger(0, object, OBJPROP_COLOR, ink);
   ObjectSetInteger(0, object, OBJPROP_STYLE, STYLE_DASH);
   ObjectSetInteger(0, object, OBJPROP_SELECTABLE, movable);
   ObjectSetInteger(0, object, OBJPROP_SELECTED, movable);
   ObjectSetInteger(0, object, OBJPROP_HIDDEN, true);
   ObjectSetString(0, object, OBJPROP_TEXT, caption);
   ObjectSetString(0, object, OBJPROP_TOOLTIP, caption);
}

double LinePrice(const string key)
{
   return SnapPrice(ObjectGetDouble(0, Name(key), OBJPROP_PRICE));
}

void UpdateLineTag(const string line, const string caption, const color ink, const datetime time)
{
   const string tag = "tag." + line;
   int x = 0, y = 0;
   if(!ChartTimePriceToXY(0, 0, time, LinePrice(line), x, y) || y < 16 ||
      y >= ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS, 0))
   {
      ObjectDelete(0, Name(tag));
      return;
   }
   if(ObjectFind(0, Name(tag)) < 0)
   {
      AddControl(tag, OBJ_LABEL, 8, y - 15, 0, 0, caption, ink);
      ObjectSetInteger(0, Name(tag), OBJPROP_CORNER, CORNER_RIGHT_UPPER);
      ObjectSetInteger(0, Name(tag), OBJPROP_ANCHOR, ANCHOR_RIGHT_UPPER);
   }
   ObjectSetInteger(0, Name(tag), OBJPROP_YDISTANCE, y - 15);
   SetText(tag, caption);
}

void RemovePreview()
{
   preview = false;
   selected = -1;
   UpdateOrderButtons();
   ObjectDelete(0, Name("line.entry"));
   ObjectDelete(0, Name("line.stop"));
   ObjectsDeleteAll(0, Name("tag."));
   SetText("lot", "Lot Size  —");
   ObjectSetInteger(0, Name("lot"), OBJPROP_COLOR, MUTED);
   SetText("loss", "—");
   SetText("budget", "—");
   SetText("profit.heading", "Est. profit");
   ObjectSetInteger(0, Name("profit.heading"), OBJPROP_COLOR, MUTED);
   ObjectSetInteger(0, Name("risk.summary"), OBJPROP_COLOR, DIVIDER);
   ObjectSetString(0, Name("profit.heading"), OBJPROP_TOOLTIP, PROFIT_TOOLTIP);
   ObjectSetInteger(0, Name("loss"), OBJPROP_COLOR, MUTED);
   ObjectSetString(0, Name("loss"), OBJPROP_TOOLTIP, "\n");
   UpdatePlaceButton(false, "Choose an order type to preview the setup.");
   for(int i = 0; i < MAX_TARGETS; ++i)
   {
      ObjectDelete(0, Name(TargetLine(i)));
      SetText("ratio." + TargetKey(i), "—");
      SetText("profit." + TargetKey(i), "—");
      ObjectSetString(0, Name("profit." + TargetKey(i)), OBJPROP_TOOLTIP, "\n");
   }
}

void SyncTargetLines()
{
   if(!preview)
      return;
   const double entry = LinePrice("line.entry");
   const double sign = IsBuy(selected) ? 1.0 : -1.0;
   const double risk = MathMax(MathAbs(entry - LinePrice("line.stop")), PriceStep());
   double last = entry;
   for(int i = 0; i < MAX_TARGETS; ++i)
   {
      const string key = TargetLine(i);
      if(i >= target_count)
      {
         ObjectDelete(0, Name(key));
         ObjectDelete(0, Name("tag." + key));
      }
      else
      {
         if(ObjectFind(0, Name(key)) < 0)
            CreateLine(key, SnapPrice(last + sign * risk), TARGET_COLOR, !fixed_ratio, TargetKey(i));
         else
         {
            ObjectSetInteger(0, Name(key), OBJPROP_SELECTABLE, !fixed_ratio);
            ObjectSetInteger(0, Name(key), OBJPROP_SELECTED, !fixed_ratio);
         }
         last = LinePrice(key);
      }
   }
}

void CalculateSizing(const double entry, const double stop, TradeSizing &sizing)
{
   double risk_value = 0.0;
   if(!ReadNumber("risk", risk_value) || risk_value <= 0.0 || (!cash_mode && risk_value > 100.0))
   {
      sizing.error = cash_mode ? "Enter a positive cash amount." : "Enter a risk % above 0 and up to 100.";
      return;
   }

   sizing.budget = cash_mode ? risk_value : AccountInfoDouble(ACCOUNT_EQUITY) * risk_value / 100.0;
   if(!MathIsValidNumber(sizing.budget) || sizing.budget <= 0.0)
   {
      sizing.error = "Risk budget must be positive.";
      return;
   }
   const double minimum = MinVolume();
   double minimum_loss = 0.0;
   const ENUM_ORDER_TYPE direction = IsBuy(selected) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(minimum <= 0.0 || VolumeStep() <= 0.0 ||
      !OrderCalcProfit(direction, _Symbol, minimum, entry, stop, minimum_loss) ||
      !MathIsValidNumber(minimum_loss) || minimum_loss >= 0.0)
   {
      sizing.error = "Unable to calculate loss at the SL.";
      return;
   }

   const double unrounded = minimum * (sizing.budget / -minimum_loss);
   const double maximum = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(maximum < minimum)
   {
      sizing.error = "Broker lot limits are unavailable.";
      return;
   }
   sizing.volume = FloorVolume(MathMin(unrounded, maximum));
   sizing.over_budget = sizing.volume < minimum - 1e-8;
   sizing.excess = sizing.over_budget ? MathMax(-minimum_loss - sizing.budget, 0.0) : 0.0;
   if(sizing.over_budget)
      sizing.volume = minimum;
   sizing.error = "";
}

string RiskLimitMessage(const TradeSizing &sizing)
{
   return "Risk limit exceeded by " + (sizing.excess < 0.005 ? "<0.01 " + currency : Money(sizing.excess)) + ".";
}

double TargetRemaining(const double full, const double &allocation[], const int index)
{
   double fraction = 0.0;
   for(int i = 0; i <= index; ++i)
      fraction += allocation[i] / 100.0;
   return NormalizeDouble(full - FloorVolume(full * fraction), 8);
}

bool CanAllocate(const double full, const double &allocation[], const int count)
{
   double previous = full;
   for(int i = 0; i < count - 1; ++i)
   {
      const double remaining = TargetRemaining(full, allocation, i);
      if(previous - remaining < MinVolume() - 1e-8 || remaining < MinVolume() - 1e-8)
         return false;
      previous = remaining;
   }
   return true;
}

bool ValidateStopPrices(const double entry, const double stop, string &error)
{
   const bool buy = IsBuy(selected);
   const double distance = buy ? entry - stop : stop - entry;
   const double step = PriceStep();
   if(entry > 0.0 && stop > 0.0 && distance >= step - step / 100.0)
      return true;
   error = buy ? "SL must be below the entry." : "SL must be above the entry.";
   return false;
}

// Recalculate from the current entry on each preview and again before submission.
bool FixedTargets(const double entry, const double stop, double &targets[], string &error)
{
   const double sign = IsBuy(selected) ? 1.0 : -1.0;
   double previous = entry;
   for(int i = 0; i < target_count; ++i)
   {
      double multiple;
      if(!ReadNumber("multiple." + TargetKey(i), multiple) || multiple <= 0.0)
      {
         error = "Enter a positive TP/SL ratio for " + TargetKey(i) + ".";
         return false;
      }
      const double price = entry + (entry - stop) * multiple;
      if(!MathIsValidNumber(price) || price <= 0.0 || !MathIsValidNumber(price / PriceStep()))
      {
         error = "Invalid fixed price for " + TargetKey(i) + ".";
         return false;
      }
      targets[i] = SnapPrice(price);
      if(targets[i] <= 0.0 || (targets[i] - previous) * sign < PriceStep() * 0.99)
      {
         error = "Increase the ratio for " + TargetKey(i) + " to keep TP prices distinct and in order.";
         return false;
      }
      previous = targets[i];
   }

   // Move the lines only once the entire set is valid.
   for(int i = 0; i < target_count; ++i)
   {
      const string key = TargetLine(i);
      if(ObjectFind(0, Name(key)) < 0)
         CreateLine(key, targets[i], TARGET_COLOR, false, TargetKey(i));
      else if(LinePrice(key) != targets[i])
         ObjectSetDouble(0, Name(key), OBJPROP_PRICE, targets[i]);
      if(LinePrice(key) != targets[i])
      {
         error = "Cannot update " + TargetKey(i) + ".";
         return false;
      }
   }
   return true;
}

bool ValidateSetup(const MqlTick &tick, double &entry, double &stop, double &targets[],
                   double &allocation[], TradeSizing &sizing, string &error)
{
   const bool buy = IsBuy(selected);
   const double sign = buy ? 1.0 : -1.0;
   const double market = buy ? tick.ask : tick.bid;
   const double minimum_distance = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   const double epsilon = PriceStep() / 100.0;

   entry = IsMarket(selected) ? SnapPrice(market) : LinePrice("line.entry");
   stop = LinePrice("line.stop");
   if(!ValidateStopPrices(entry, stop, error))
   {
      sizing.error = error;
      return false;
   }
   CalculateSizing(entry, stop, sizing);
   sizing.invalid_ratio = fixed_ratio && !FixedTargets(entry, stop, targets, error);
   if(sizing.invalid_ratio)
      return false;

   if(!IsMarket(selected))
   {
      const bool limit = selected == 2 || selected == 3;
      const double distance = (entry - market) * sign * (limit ? -1.0 : 1.0);
      if(distance < MathMax(PriceStep(), minimum_distance) - epsilon)
      {
         error = "Pending entry is on the wrong side or too close.";
         return false;
      }
   }

   const double protection_reference = IsMarket(selected) ? (buy ? tick.bid : tick.ask) : entry;
   if((protection_reference - stop) * sign < MathMax(PriceStep(), minimum_distance) - epsilon)
   {
      error = "SL is too close for this broker.";
      return false;
   }

   double previous = entry;
   for(int i = 0; i < target_count; ++i)
   {
      if(!fixed_ratio)
         targets[i] = LinePrice(TargetLine(i));
      if(targets[i] <= 0.0 || (targets[i] - previous) * sign < PriceStep() - epsilon)
      {
         error = "Set TP prices in order away from entry.";
         return false;
      }
      previous = targets[i];
   }
   if((previous - protection_reference) * sign < MathMax(PriceStep(), minimum_distance) - epsilon)
   {
      error = "Final TP is too close for this broker.";
      return false;
   }

   double total;
   if(!ReadAllocations(allocation, total))
   {
      error = "Active TP percentages must total 100%.";
      return false;
   }
   if(sizing.error != "")
   {
      error = sizing.error;
      return false;
   }
   if(sizing.over_budget)
   {
      error = RiskLimitMessage(sizing);
      return false;
   }
   if(!CanAllocate(sizing.volume, allocation, target_count))
   {
      error = "Lot size is too small for these TP splits.";
      return false;
   }
   return true;
}

string FormatEstimate(const ENUM_ORDER_TYPE direction, const double volume,
                      const double entry, const double exit_price)
{
   double amount = 0.0;
   if(!OrderCalcProfit(direction, _Symbol, volume, entry, exit_price, amount) ||
      !MathIsValidNumber(amount))
      return "—";
   return (amount > 0.0 ? "+" : "") + DoubleToString(amount, 2);
}

string FormatLots(const double volume)
{
   int digits = 2;
   while(digits < 8 && MathAbs(NormalizeDouble(volume, digits) - volume) > 1e-9)
      ++digits;
   return DoubleToString(volume, digits);
}

string UpdateStopEstimate(const bool available, const TradeSizing &sizing,
                          const double entry, const double stop, const string error)
{
   const ENUM_ORDER_TYPE direction = IsBuy(selected) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   const string estimate = available ? FormatEstimate(direction, sizing.volume, entry, stop) : "—";
   const bool has_loss = estimate != "—";
   const bool over_budget = available && sizing.over_budget;
   const string amount = has_loss ? estimate + " " + currency : LOSS_UNAVAILABLE;
   const string caption = has_loss ? "SL  " + amount : "SL";
   const string detail = has_loss ? "Estimated loss before any TP fills, commission or swap."
                                  : (available ? "Unable to calculate loss at the SL." : error);
   SetText("lot", "Lot Size  " + (available ? FormatLots(sizing.volume) : "—"));
   ObjectSetInteger(0, Name("lot"), OBJPROP_COLOR, !available ? MUTED : (over_budget ? WARNING_COLOR : PALE));
   SetText("loss", amount);
   SetText("budget", available ? Money(sizing.budget) : "—");
   ObjectSetInteger(0, Name("risk.summary"), OBJPROP_COLOR, over_budget ? WARNING_COLOR : DIVIDER);
   ObjectSetInteger(0, Name("loss"), OBJPROP_COLOR, has_loss ? STOP_COLOR : MUTED);
   ObjectSetString(0, Name("loss"), OBJPROP_TOOLTIP, detail);
   ObjectSetString(0, Name("line.stop"), OBJPROP_TOOLTIP, caption + "\n" + detail);
   return caption;
}

void RefreshPreview()
{
   double values[4], total;
   const bool valid = ReadAllocations(values, total);
   SetText("total", DoubleToString(total, 2) + "% allocated");
   ObjectSetInteger(0, Name("total"), OBJPROP_COLOR, valid ? TARGET_COLOR : STOP_COLOR);
   if(!preview)
   {
      UpdatePlaceButton(false, "Choose an order type to preview the setup.");
      ChartRedraw();
      return;
   }

   MqlTick tick;
   const bool has_quote = SymbolInfoTick(_Symbol, tick) && tick.bid > 0.0 && tick.ask > 0.0;
   if(has_quote && IsMarket(selected))
      ObjectSetDouble(0, Name("line.entry"), OBJPROP_PRICE,
                      SnapPrice(IsBuy(selected) ? tick.ask : tick.bid));
   const double entry = LinePrice("line.entry");
   const double stop = LinePrice("line.stop");
   const double sign = IsBuy(selected) ? 1.0 : -1.0;
   const double risk = (entry - stop) * sign;
   double checked_entry, checked_stop, targets[4], allocation[4];
   string error = "Waiting for a current market quote.";
   TradeSizing sizing = {};
   sizing.error = error;
   const bool ready = has_quote &&
                      ValidateSetup(tick, checked_entry, checked_stop, targets, allocation, sizing, error);
   const ENUM_ORDER_TYPE direction = IsBuy(selected) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   const bool can_estimate = sizing.error == "";
   const string stop_caption = UpdateStopEstimate(can_estimate, sizing, entry, stop, sizing.error);
   if(has_quote)
   {
      UpdateLineTag("line.entry", "Entry", ENTRY_COLOR, tick.time);
      UpdateLineTag("line.stop", stop_caption, STOP_COLOR, tick.time);
   }
   else
      ObjectsDeleteAll(0, Name("tag."));

   const bool estimate_targets = can_estimate && valid && !sizing.invalid_ratio;
   const bool full_lot = estimate_targets && !CanAllocate(sizing.volume, values, target_count);
   SetText("profit.heading", full_lot ? "Full-lot profit" : "Est. profit");
   ObjectSetInteger(0, Name("profit.heading"), OBJPROP_COLOR, full_lot ? WARNING_COLOR : MUTED);
   const string profit_detail = full_lot
      ? "This volume cannot be split. Each amount assumes the full lot closes at that TP."
      : PROFIT_TOOLTIP;
   ObjectSetString(0, Name("profit.heading"), OBJPROP_TOOLTIP, profit_detail);
   double remaining = sizing.volume;
   double previous = entry;
   const double step = PriceStep();
   for(int i = 0; i < target_count; ++i)
   {
      const string target = TargetKey(i);
      const double price = LinePrice(TargetLine(i));
      const double reward = (price - entry) * sign;
      const string ratio = !sizing.invalid_ratio && risk > 0.0 && reward > 0.0 ? "1:" + DoubleToString(reward / risk, 2) : "—";
      string profit = "—";
      if(estimate_targets)
      {
         const double after_close = full_lot || i == target_count - 1 ? 0.0
                                  : TargetRemaining(sizing.volume, values, i);
         const double close_volume = full_lot ? sizing.volume : NormalizeDouble(remaining - after_close, 8);
         if(price > 0.0 && reward > 0.0 && (price - previous) * sign >= step - step / 100.0)
            profit = FormatEstimate(direction, close_volume, entry, price);
         remaining = after_close;
      }
      previous = price;
      const string amount = profit == "—" ? profit : profit + " " + currency;
      const string caption = target + "  " + ratio +
                             (profit == "—" ? "" : "  |  " + amount + (full_lot ? " (full lot)" : ""));
      ObjectSetString(0, Name(TargetLine(i)), OBJPROP_TOOLTIP, caption + "\n" + profit_detail);
      ObjectSetString(0, Name("profit." + target), OBJPROP_TOOLTIP, caption + "\n" + profit_detail);
      if(has_quote)
         UpdateLineTag(TargetLine(i), caption, TARGET_COLOR, tick.time);
      SetText("ratio." + target, ratio);
      SetText("profit." + target, amount);
   }

   const bool over_budget = can_estimate && sizing.over_budget;
   const string message = over_budget && !sizing.invalid_ratio ? RiskLimitMessage(sizing) : error;
   UpdatePlaceButton(ready, ready ? "Submit " + order_names[selected] + "." : message);
   if(ready)
      Status("Ready to place " + order_names[selected] + ".");
   else
      Status(message, over_budget ? WARNING_COLOR : STOP_COLOR);
}

void StartPreview(const int choice)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick) || tick.bid <= 0.0 || tick.ask <= 0.0)
   {
      Status("Waiting for a current market quote.", STOP_COLOR);
      return;
   }
   RemovePreview();
   preview = true;
   selected = choice;
   UpdateOrderButtons();
   const bool buy = IsBuy(choice);
   const double sign = buy ? 1.0 : -1.0;
   const double minimum = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   const double distance = MathMax(MathMax(50 * _Point, 12 * PriceStep()),
                                   minimum + tick.ask - tick.bid + 3 * PriceStep());
   double entry = buy ? tick.ask : tick.bid;
   if(!IsMarket(choice))
      entry += sign * distance * (choice < 4 ? -1.0 : 1.0);
   entry = SnapPrice(entry);
   CreateLine("line.entry", entry, ENTRY_COLOR, !IsMarket(choice), "Entry");
   CreateLine("line.stop", SnapPrice(entry - sign * distance), STOP_COLOR, true, "SL");
   SyncTargetLines();
   RefreshPreview();
}

bool SavePlan()
{
   if(!FileSeek(state_file, 0, SEEK_SET) || FileWriteStruct(state_file, plan) != sizeof(plan))
   {
      Print("Chart Trading Manager could not save its trade plan. Error ", GetLastError());
      return false;
   }
   FileFlush(state_file);
   return true;
}

void ClearPlan()
{
   ZeroMemory(plan);
   plan.version = PLAN_VERSION;
   SavePlan();
}

bool Netting()
{
   return AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING;
}

ulong FindPosition(const bool include_foreign = false)
{
   for(int i = PositionsTotal() - 1; i >= 0; --i)
   {
      const ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if(include_foreign || (ulong)PositionGetInteger(POSITION_MAGIC) == MagicNumber)
         return ticket;
   }
   return 0;
}

bool HasWorkingOrder(const bool include_foreign = false)
{
   for(int i = OrdersTotal() - 1; i >= 0; --i)
   {
      if(OrderGetTicket(i) == 0 || OrderGetString(ORDER_SYMBOL) != _Symbol)
         continue;
      if(include_foreign || (ulong)OrderGetInteger(ORDER_MAGIC) == MagicNumber)
         return true;
   }
   return false;
}

bool Accepted(const uint retcode)
{
   return retcode == TRADE_RETCODE_DONE || retcode == TRADE_RETCODE_DONE_PARTIAL ||
          retcode == TRADE_RETCODE_PLACED;
}

bool Uncertain(const uint retcode)
{
   return retcode == TRADE_RETCODE_TIMEOUT || retcode == TRADE_RETCODE_CONNECTION;
}

void Place()
{
   if(!preview)
   {
      Status("Choose an order type first.", STOP_COLOR);
      return;
   }
   if(!TerminalInfoInteger(TERMINAL_CONNECTED))
   {
      Status("Connect MT5 to the broker to place an order.", STOP_COLOR);
      return;
   }
   const bool netting = Netting();
   if(plan.count > 0 || FindPosition(netting) != 0 || HasWorkingOrder(netting))
   {
      Status("An order or position already uses this setup.", STOP_COLOR);
      return;
   }

   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick) || tick.bid <= 0.0 || tick.ask <= 0.0)
   {
      Status("Waiting for a current market quote.", STOP_COLOR);
      return;
   }

   double entry, stop, targets[4], allocation[4];
   TradeSizing sizing = {};
   string error;
   if(!ValidateSetup(tick, entry, stop, targets, allocation, sizing, error))
   {
      Status(error, STOP_COLOR);
      return;
   }
   const double final_tp = targets[target_count - 1];
   if(IsMarket(selected))
   {
      if(!trade.SetTypeFillingBySymbol(_Symbol))
      {
         Status("No supported market filling mode.", STOP_COLOR);
         return;
      }
   }
   else
      trade.SetTypeFilling(ORDER_FILLING_RETURN);

   ZeroMemory(plan);
   plan.version = PLAN_VERSION;
   plan.count = target_count;
   plan.side = IsBuy(selected) ? 1 : -1;
   for(int i = 0; i < target_count; ++i)
   {
      plan.target[i] = targets[i];
      plan.allocation[i] = allocation[i];
   }
   if(!SavePlan())
   {
      ClearPlan();
      Status("Could not save setup. Order was not sent.", STOP_COLOR);
      return;
   }

   submitted_at = TimeLocal();
   const ENUM_ORDER_TYPE type = order_types[selected];
   if(IsMarket(selected))
      trade.PositionOpen(_Symbol, type, sizing.volume, entry, stop, final_tp, "Chart Trading Manager");
   else
      trade.OrderOpen(_Symbol, type, sizing.volume, 0.0, entry, stop, final_tp,
                      ORDER_TIME_GTC, 0, "Chart Trading Manager");

   const uint result = trade.ResultRetcode();
   if(Accepted(result))
   {
      RemovePreview();
      Status("Order accepted.");
   }
   else if(Uncertain(result))
   {
      RemovePreview();
      Status("Order outcome pending broker confirmation.", STOP_COLOR);
   }
   else
   {
      ClearPlan();
      Status("Order rejected: " + trade.ResultRetcodeDescription(), STOP_COLOR);
   }
}

bool SendPartialClose(const ulong ticket, const int side, const double volume, const MqlTick &tick,
                      MqlTradeResult &result)
{
   const long filling = SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   const long execution = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_EXEMODE);
   MqlTradeRequest request = {};
   request.action = TRADE_ACTION_DEAL;
   request.symbol = _Symbol;
   request.position = ticket;
   request.magic = MagicNumber;
   request.type = side > 0 ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
   request.price = side > 0 ? tick.bid : tick.ask;
   request.deviation = DeviationPoints;
   request.volume = volume;
   request.comment = "CTM partial TP";

   if(execution == SYMBOL_TRADE_EXECUTION_REQUEST || execution == SYMBOL_TRADE_EXECUTION_INSTANT ||
      (filling & SYMBOL_FILLING_FOK) != 0)
      request.type_filling = ORDER_FILLING_FOK;
   else if((filling & SYMBOL_FILLING_IOC) != 0)
      request.type_filling = ORDER_FILLING_IOC;
   else
      request.type_filling = ORDER_FILLING_RETURN;

   return OrderSend(request, result) && Accepted(result.retcode);
}

bool MoveToBreakeven(const ulong ticket, const MqlTick &tick)
{
   const double entry = SnapPrice(PositionGetDouble(POSITION_PRICE_OPEN));
   const double current = PositionGetDouble(POSITION_SL);
   if(current > 0.0 && (current - entry) * plan.side >= -PriceStep() / 100.0)
      return true;

   const long stops = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   const long freeze = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   const double price = plan.side > 0 ? tick.bid : tick.ask;
   if((price - entry) * plan.side <= MathMax(stops, freeze) * _Point)
      return false;

   trade.PositionModify(ticket, entry, PositionGetDouble(POSITION_TP));
   const uint code = trade.ResultRetcode();
   if(code == TRADE_RETCODE_DONE || code == TRADE_RETCODE_NO_CHANGES)
      return true;
   Status("BE update pending: " + trade.ResultRetcodeDescription(), STOP_COLOR);
   return false;
}

void Manage()
{
   if(plan.count == 0 || !TerminalInfoInteger(TERMINAL_CONNECTED) || HasWorkingOrder())
      return;
   const ulong ticket = FindPosition();
   if(ticket == 0)
   {
      if(Netting() && PositionSelect(_Symbol))
      {
         Status("Netting position ownership changed. Management paused.", STOP_COLOR);
         return;
      }
      if(TimeLocal() - submitted_at >= 30)
      {
         ClearPlan();
         if(!preview)
            Status("No active managed order or position.");
      }
      return;
   }
   if(plan.count == 1)
      return;

   const ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
   const ulong id = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
   if((type == POSITION_TYPE_BUY) != (plan.side > 0) || (plan.position_id != 0 && plan.position_id != id))
   {
      Status("Position changed. Management paused.", STOP_COLOR);
      return;
   }

   const double current = PositionGetDouble(POSITION_VOLUME);
   if(plan.initial_volume <= 0.0)
   {
      if(!CanAllocate(current, plan.allocation, plan.count))
      {
         Status("Filled volume is too small for the TP splits.", STOP_COLOR);
         return;
      }
      plan.position_id = id;
      plan.initial_volume = current;
      if(!SavePlan())
      {
         plan.initial_volume = 0.0;
         return;
      }
   }
   if(current > plan.initial_volume + VolumeStep() / 2.0)
   {
      Status("Position volume increased. Management paused.", STOP_COLOR);
      return;
   }

   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick) || tick.bid <= 0.0 || tick.ask <= 0.0 ||
      GetTickCount64() < next_attempt)
      return;

   const int index = plan.next_target;
   if(index >= plan.count - 1)
      return;
   const double remaining = TargetRemaining(plan.initial_volume, plan.allocation, index);
   const double price = plan.side > 0 ? tick.bid : tick.ask;

   if(!plan.triggered)
   {
      if((price - plan.target[index]) * plan.side < 0.0)
         return;
      plan.triggered = 1;
      if(!SavePlan())
      {
         plan.triggered = 0;
         return;
      }
   }

   if(current <= remaining + VolumeStep() / 2.0)
   {
      if(index == 0 && !MoveToBreakeven(ticket, tick))
      {
         next_attempt = GetTickCount64() + 2000;
         return;
      }
      ++plan.next_target;
      plan.triggered = 0;
      if(!SavePlan())
      {
         --plan.next_target;
         plan.triggered = 1;
         return;
      }
      if(!preview)
         Status(TargetKey(index) + (index == 0 ? " filled. SL moved to entry." : " filled."));
      return;
   }

   // A rejected or partially filled close can be retried when the TP is reachable again.
   if((price - plan.target[index]) * plan.side < 0.0)
      return;

   const double volume = NormalizeDouble(current - remaining, 8);
   if(volume < MinVolume() - 1e-8)
   {
      Status("Remaining partial close is below minimum lot.", STOP_COLOR);
      return;
   }

   MqlTradeResult result = {};
   const bool sent = SendPartialClose(ticket, plan.side, volume, tick, result);
   next_attempt = GetTickCount64() + (Uncertain(result.retcode) ? 30000 : 1500);
   if(!sent)
      Status("Partial close pending, broker code " + (string)result.retcode, STOP_COLOR);
}

int OnInit()
{
   if(MagicNumber == 0 || PriceStep() <= 0.0 || VolumeStep() <= 0.0 || MinVolume() <= 0.0)
      return INIT_PARAMETERS_INCORRECT;

   const string state_key = AccountInfoString(ACCOUNT_SERVER) + "|" + _Symbol;
   const uint hash = TextHash(state_key);
   // The exclusive file handle enforces a single manager for this symbol and magic.
   const string file_name = "CTM_" + (string)AccountInfoInteger(ACCOUNT_LOGIN) +
                            "_" + (string)hash + "_" + (string)MagicNumber + ".bin";
   state_file = FileOpen(file_name, FILE_BIN | FILE_READ | FILE_WRITE);
   if(state_file == INVALID_HANDLE)
   {
      Print("Cannot open Chart Trading Manager state. Check for another chart using the same magic. Error ",
            GetLastError());
      return INIT_FAILED;
   }

   if(FileSize(state_file) == 0)
      ClearPlan();
   else if(FileReadStruct(state_file, plan) != sizeof(plan) || plan.version != PLAN_VERSION ||
           plan.count < 0 || plan.count > MAX_TARGETS || plan.next_target < 0 ||
           plan.next_target >= MAX_TARGETS || (plan.count > 0 && MathAbs(plan.side) != 1))
   {
      Print("Chart Trading Manager could not read its saved trade plan.");
      return INIT_FAILED;
   }

   submitted_at = TimeLocal();
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(DeviationPoints);
   trade.SetMarginMode();
   currency = AccountInfoString(ACCOUNT_CURRENCY);
   board_file = file_name + ".board";
   preview = false;
   selected = -1;
   BoardDefaults();
   RemovePreview();
   const bool restored = RestoreBoard();
   UpdateAllocationControls();
   RefreshPreview();
   if(!restored)
      Status("Invalid board settings. Using defaults.", WARNING_COLOR);
   else if(plan.count > 0)
      Status("Saved management plan loaded.");
   else
      Status("Choose an order type.");
   if(!EventSetTimer(1))
      return INIT_FAILED;
   board_ready = true;
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   SaveBoard();
   board_ready = false;
   if(state_file != INVALID_HANDLE)
      FileClose(state_file);
   state_file = INVALID_HANDLE;
   ObjectsDeleteAll(0, UI);
   ChartRedraw();
}

void OnTick()
{
   Manage();
   if(preview && IsMarket(selected))
      RefreshPreview();
}

void OnTimer()
{
   if(reset_until != 0 && GetTickCount64() > reset_until)
   {
      reset_until = 0;
      SetText("panel.reset", "Reset");
   }
   Manage();
   if(preview && !IsMarket(selected))
      RefreshPreview();
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id == CHARTEVENT_CHART_CHANGE)
   {
      if(auto_fit)
         LayoutPanel(true);
      if(preview)
         RefreshPreview();
      return;
   }
   if(StringFind(sparam, UI) != 0)
      return;
   const string key = StringSubstr(sparam, StringLen(UI));

   if(id == CHARTEVENT_OBJECT_DRAG && StringFind(key, "line.") == 0)
   {
      ObjectSetDouble(0, sparam, OBJPROP_PRICE, LinePrice(key));
      RefreshPreview();
      return;
   }
   if(id == CHARTEVENT_OBJECT_ENDEDIT)
   {
      SaveBoard();
      RefreshPreview();
      return;
   }
   if(id != CHARTEVENT_OBJECT_CLICK || ObjectGetInteger(0, sparam, OBJPROP_TYPE) != OBJ_BUTTON)
      return;

   ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
   if(key == "panel.more" || key == "panel.less" || key == "panel.auto")
   {
      AdjustBoard(key);
      return;
   }
   if(key == "panel.reset")
   {
      const ulong now = GetTickCount64();
      if(reset_until == 0 || now > reset_until)
      {
         reset_until = now + 5000;
         SetText(key, "Confirm?");
         return;
      }
      RemovePreview();
      ObjectsDeleteAll(0, UI);
      BoardDefaults();
      UpdateAllocationControls();
      RefreshPreview();
      Status("Board settings reset.");
      SaveBoard();
      return;
   }
   if(key == "panel.toggle")
   {
      TogglePanel();
      SaveBoard();
      RefreshPreview();
      return;
   }
   if(panel_collapsed)
      return;

   if(key == "fix.ratio")
   {
      fixed_ratio = !fixed_ratio;
      SaveBoard();
      UpdateAllocationControls();
      SyncTargetLines();
      RefreshPreview();
   }
   else if(key == "mode")
   {
      cash_mode = !cash_mode;
      SaveBoard();
      SetText("mode", cash_mode ? (currency == "USD" ? "$" : currency) : "%");
      RefreshPreview();
   }
   else if(key == "be" || key == "targets")
   {
      if(key == "be")
      {
         breakeven = !breakeven;
         if(!breakeven)
            target_count = 1;
      }
      else if(breakeven)
         target_count = target_count % MAX_TARGETS + 1;
      else
      {
         Status("Turn BE on to use multiple targets.", STOP_COLOR);
         return;
      }
      ResetAllocations();
      SaveBoard();
      SyncTargetLines();
      RefreshPreview();
   }
   else if(StringFind(key, "order.") == 0)
      StartPreview((int)StringToInteger(StringSubstr(key, 6)));
   else if(key == "cancel")
   {
      RemovePreview();
      Status("Setup cleared.");
   }
   else if(key == "place")
      Place();
}
