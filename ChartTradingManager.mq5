#property version "1.01"
#property strict

#include <Trade/Trade.mqh>

input ulong MagicNumber = 26121301;
input ulong DeviationPoints = 10;

const string UI = "CTM.";
const int PLAN_VERSION = 1;
const int MAX_TARGETS = 4;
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

CTrade trade;
TradePlan plan;
int state_file = INVALID_HANDLE;
bool cash_mode = false;
bool breakeven = false;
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

void SetText(const string key, const string value)
{
   if(ObjectGetString(0, Name(key), OBJPROP_TEXT) != value)
      ObjectSetString(0, Name(key), OBJPROP_TEXT, value);
}

string ReadText(const string key)
{
   return ObjectGetString(0, Name(key), OBJPROP_TEXT);
}

void SetVisible(const string key, const bool visible)
{
   const string object = Name(key);
   const long visibility = visible ? OBJ_ALL_PERIODS : OBJ_NO_PERIODS;
   if(ObjectGetInteger(0, object, OBJPROP_TIMEFRAMES) != visibility)
      ObjectSetInteger(0, object, OBJPROP_TIMEFRAMES, visibility);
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
}

void BuildPanel()
{
   const int left = 42;
   const int right = 302;
   const int column = 240;
   const int area = right + column - left;
   AddControl("panel", OBJ_RECTANGLE_LABEL, 16, 26, 552, 672, "", DIVIDER, PANEL);
   AddControl("title", OBJ_LABEL, left, 46, 0, 0, "Chart Trading Manager", PALE);
   AddControl("rule.risk", OBJ_RECTANGLE_LABEL, left, 86, area, 2, "", DIVIDER, DIVIDER);
   AddControl("mode.label", OBJ_LABEL, left, 103, 0, 0, "Risk mode", MUTED);
   AddControl("risk.label", OBJ_LABEL, right, 103, 0, 0, "Risk value", MUTED);
   AddControl("mode", OBJ_BUTTON, left, 130, column, 40, "%", PALE);
   AddControl("risk", OBJ_EDIT, right, 130, column, 40, "1.00", PALE);
   AddControl("be", OBJ_BUTTON, left, 182, column, 40, "Breakeven Off", PALE);
   AddControl("targets", OBJ_BUTTON, right, 182, column, 40, "1 target", MUTED);

   AddControl("order.label", OBJ_LABEL, left, 242, 0, 0, "Order type", MUTED);
   for(int i = 0; i < 6; ++i)
      AddControl("order." + (string)i, OBJ_BUTTON, IsBuy(i) ? left : right,
                 270 + (i / 2) * 48, column, 38, order_names[i], PALE,
                 IsBuy(i) ? BUY_COLOR : SELL_COLOR);

   AddControl("rule.targets", OBJ_RECTANGLE_LABEL, left, 422, area, 2, "", DIVIDER, DIVIDER);
   AddControl("allocation.label", OBJ_LABEL, left, 441, 0, 0, "Take profit", PALE);
   AddControl("total", OBJ_LABEL, right + column, 441, 0, 0, "100.00% allocated", TARGET_COLOR);
   ObjectSetInteger(0, Name("total"), OBJPROP_ANCHOR, ANCHOR_RIGHT_UPPER);

   const int share_width = 112;
   const int share_gap = (area - share_width * MAX_TARGETS) / (MAX_TARGETS - 1);
   for(int i = 0; i < MAX_TARGETS; ++i)
   {
      const int x = left + i * (share_width + share_gap);
      const string target = TargetKey(i);
      AddControl("label." + target, OBJ_LABEL, x + share_width / 2, 473, 0, 0, target, MUTED);
      ObjectSetInteger(0, Name("label." + target), OBJPROP_ANCHOR, ANCHOR_UPPER);
      AddControl("share." + target, OBJ_EDIT, x, 500, share_width, 38, i == 0 ? "100" : "0", PALE);
      AddControl("ratio." + target, OBJ_LABEL, x + share_width / 2, 548, 0, 0, "", TARGET_COLOR);
      ObjectSetInteger(0, Name("ratio." + target), OBJPROP_ANCHOR, ANCHOR_UPPER);
   }
   AddControl("cancel", OBJ_BUTTON, left, 579, column, 42, "Cancel setup", MUTED);
   AddControl("place", OBJ_BUTTON, right, 579, column, 42, "Place order", PALE, ACTION_COLOR);
   for(int row = 0; row < 3; ++row)
      AddControl("status." + (string)row, OBJ_LABEL, left, 632 + row * 20, 0, 0, "", PALE);
   Status("Choose an order type.");
}

void UpdateAllocationControls()
{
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
      if(!active || !preview)
         SetVisible("ratio." + target, false);
      ObjectSetInteger(0, Name(key), OBJPROP_READONLY, !enabled);
      ObjectSetInteger(0, Name(key), OBJPROP_COLOR, enabled ? PALE : MUTED);
   }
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
   for(int i = 0; i < MAX_TARGETS; ++i)
   {
      ObjectDelete(0, Name(TargetLine(i)));
      SetLabel("ratio." + TargetKey(i), "");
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
            CreateLine(key, SnapPrice(last + sign * risk), TARGET_COLOR, true, TargetKey(i));
         last = LinePrice(key);
      }
   }
}

bool CalculateVolume(const double entry, const double stop, double &volume, string &error)
{
   double risk_value = 0.0;
   if(!ReadNumber("risk", risk_value) || risk_value <= 0.0 || (!cash_mode && risk_value > 100.0))
   {
      error = cash_mode ? "Enter a positive cash amount." : "Enter a risk % above 0 and up to 100.";
      return false;
   }

   const double budget = cash_mode ? risk_value : AccountInfoDouble(ACCOUNT_EQUITY) * risk_value / 100.0;
   const double minimum = MinVolume();
   double minimum_loss = 0.0;
   const ENUM_ORDER_TYPE direction = IsBuy(selected) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(!OrderCalcProfit(direction, _Symbol, minimum, entry, stop, minimum_loss) || minimum_loss >= 0.0)
   {
      error = "Unable to calculate loss at the SL.";
      return false;
   }

   const double unrounded = minimum * budget / -minimum_loss;
   volume = FloorVolume(MathMin(unrounded, SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX)));
   if(volume < minimum - 1e-8)
   {
      error = "Risk amount is below the minimum lot.";
      return false;
   }
   return true;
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

bool ValidateSetup(const MqlTick &tick, double &entry, double &stop, double &targets[],
                   double &allocation[], double &volume, string &error)
{
   const bool buy = IsBuy(selected);
   const double sign = buy ? 1.0 : -1.0;
   const double market = buy ? tick.ask : tick.bid;
   const double minimum_distance = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   const double epsilon = PriceStep() / 100.0;

   entry = IsMarket(selected) ? SnapPrice(market) : LinePrice("line.entry");
   stop = LinePrice("line.stop");
   if(entry <= 0.0 || stop <= 0.0 || (entry - stop) * sign < PriceStep() - epsilon)
   {
      error = buy ? "SL must be below the entry." : "SL must be above the entry.";
      return false;
   }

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
   if(!CalculateVolume(entry, stop, volume, error))
      return false;
   if(!CanAllocate(volume, allocation, target_count))
   {
      error = "Lot size is too small for these TP splits.";
      return false;
   }
   return true;
}

void RefreshPreview()
{
   double values[4], total;
   const bool valid = ReadAllocations(values, total);
   SetText("total", DoubleToString(total, 2) + "% allocated");
   ObjectSetInteger(0, Name("total"), OBJPROP_COLOR, valid ? TARGET_COLOR : STOP_COLOR);
   if(!preview)
   {
      ChartRedraw();
      return;
   }

   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick) || tick.bid <= 0.0 || tick.ask <= 0.0)
      return;
   if(IsMarket(selected))
      ObjectSetDouble(0, Name("line.entry"), OBJPROP_PRICE,
                      SnapPrice(IsBuy(selected) ? tick.ask : tick.bid));
   const double entry = LinePrice("line.entry");
   const double stop = LinePrice("line.stop");
   const double sign = IsBuy(selected) ? 1.0 : -1.0;
   const double risk = (entry - stop) * sign;
   UpdateLineTag("line.entry", "Entry", ENTRY_COLOR, tick.time);
   UpdateLineTag("line.stop", "SL", STOP_COLOR, tick.time);
   for(int i = 0; i < MAX_TARGETS; ++i)
   {
      string text = "";
      if(i < target_count)
      {
         const double reward = (LinePrice(TargetLine(i)) - entry) * sign;
         text = "—";
         if(risk > 0.0 && reward > 0.0)
            text = "1:" + DoubleToString(reward / risk, 2);
         const string caption = TargetKey(i) + "  " + text;
         ObjectSetString(0, Name(TargetLine(i)), OBJPROP_TOOLTIP, caption);
         UpdateLineTag(TargetLine(i), caption, TARGET_COLOR, tick.time);
      }
      SetLabel("ratio." + TargetKey(i), text);
   }

   double checked_entry, checked_stop, targets[4], allocation[4], volume;
   string error;
   if(ValidateSetup(tick, checked_entry, checked_stop, targets, allocation, volume, error))
      Status(order_names[selected] + "  |  " + DoubleToString(volume, 8) + " lots");
   else
      Status(error, STOP_COLOR);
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

   double entry, stop, targets[4], allocation[4], volume;
   string error;
   if(!ValidateSetup(tick, entry, stop, targets, allocation, volume, error))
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
      trade.PositionOpen(_Symbol, type, volume, entry, stop, final_tp, "Chart Trading Manager");
   else
      trade.OrderOpen(_Symbol, type, volume, 0.0, entry, stop, final_tp,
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
   uint hash = 2166136261;
   for(int i = 0; i < StringLen(state_key); ++i)
   {
      hash ^= StringGetCharacter(state_key, i);
      hash *= 16777619;
   }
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
   BuildPanel();
   UpdateAllocationControls();
   RefreshPreview();
   if(plan.count > 0)
      Status("Saved management plan loaded.");
   if(!EventSetTimer(1))
      return INIT_FAILED;
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(state_file != INVALID_HANDLE)
      FileClose(state_file);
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
   Manage();
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id == CHARTEVENT_CHART_CHANGE && preview)
   {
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
      RefreshPreview();
      return;
   }
   if(id != CHARTEVENT_OBJECT_CLICK || ObjectGetInteger(0, sparam, OBJPROP_TYPE) != OBJ_BUTTON)
      return;

   ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
   if(key == "mode")
   {
      cash_mode = !cash_mode;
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
