//+------------------------------------------------------------------+
//|                                   FOREX_NEWS_SENTIMENT_EA_v1.mq5 |
//|                               Yahoo Finance News Sentiment       |
//|                               Free RSS Feeds - No API Key Needed |
//|                               DESIGNED FOR FOREX & GOLD          |
//+------------------------------------------------------------------+
#property copyright "News Sentiment Strategy"
#property version   "1.0"
#property strict

#include <Trade/Trade.mqh>

//=== INPUTS ========================================================
input group "=== Yahoo Finance Settings ==="
input string   InpNewsURL1         = "https://finance.yahoo.com/news/rssindex";
input string   InpNewsURL2         = "https://feeds.finance.yahoo.com/rss/2.0/headline?s=USD";
input string   InpNewsURL3         = "https://feeds.finance.yahoo.com/rss/2.0/headline?s=EURO";
input int      InpRefreshMinutes   = 5;
input int      InpMaxArticles      = 100;

input group "=== Forex/Gold Keywords to Track ==="
input string   InpForexSearch      = "dollar,forex,currency,euro,gbp,jpy,gold,silver,xauusd,fed,interest rates,inflation";
input string   InpFearKeywords     = "crash,plunge,bloodbath,liquidation,panic,sell,dead,worst,fear,fears,fearful,scared,terrified,horror,disaster,collapse,freefall,drop,plummet,tanking,bleeding,bloody,red,loss,losses,suffer,suffering,pain,painful,capitulation,surrender,give up,oversold,despair,gloom,doom,dark,negative,bearish,bear,recession,depression,crisis,bankrupt,bankruptcy,failed,failure,breakdown,meltdown,unraveling,weak,weakening,decline,downturn,slump,contraction,hard landing,stall,stagnation,volatility,turbulence,uncertainty,risk off,safe haven";
input string   InpGreedKeywords    = "surge,soars,soaring,rocket,rocketing,boom,booming,gain,gains,profit,profits,win,winning,winner,bullish,bull,optimistic,optimism,excited,excitement,euphoria,peak,top,high,new high,breakout,breakthrough,rip,ripping,launch,massive,huge,monster,insane,crazy,wild,unstoppable,strong,strengthening,rally,rallies,upside,momentum,risk on,hawkish,tightening,hike,raise,increase,higher";

input group "=== Sentiment Thresholds (AGGRESSIVE) ==="
input double   InpBuyThreshold     = -0.05;    // Any fear triggers BUY (for safe havens like Gold, USD)
input double   InpSellThreshold    = 0.05;     // Any greed triggers SELL
input int      InpMinKeywordMatches = 1;       // Single keyword can trigger trade

input group "=== Risk Management ==="
input double   InpRiskPercent      = 0.5;
input double   InpATRMultiplierSL  = 1.2;      // Tighter for Forex
input double   InpATRMultiplierTP  = 2.0;      // 1:1.66 risk reward
input int      InpATRPeriod        = 14;
input int      InpMaxDailyTrades   = 10;
input int      InpMaxConcurrentOrders = 5;     // Max 5 concurrent positions
input int      InpMagicNumber      = 888999;

input group "=== Technical Filter (OPTIONAL) ==="
input bool     InpUseTrendFilter   = false;
input int      InpTrendEMA         = 200;

//=== GLOBAL VARIABLES ==============================================
CTrade    trade;
int       atrHandle, trendHandle;
datetime  lastNewsFetch;
datetime  currentDay;
int       dailyTrades;
double    currentSentiment;
int       fearMatchCount;
int       greedMatchCount;

string    fearKeywords[];
string    greedKeywords[];

//+------------------------------------------------------------------+
//| INITIALIZATION                                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   atrHandle = iATR(_Symbol, PERIOD_CURRENT, InpATRPeriod);
   trendHandle = iMA(_Symbol, PERIOD_CURRENT, InpTrendEMA, 0, MODE_EMA, PRICE_CLOSE);

   if(atrHandle == INVALID_HANDLE || trendHandle == INVALID_HANDLE)
   {
      Print("Indicator creation failed");
      return INIT_FAILED;
   }

   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(50);

   ParseKeywords(InpFearKeywords, fearKeywords);
   ParseKeywords(InpGreedKeywords, greedKeywords);

   Print("══════════════════════════════════════════════════════════════");
   Print("FOREX & GOLD NEWS SENTIMENT EA v1.0 - YAHOO FINANCE");
   Print("Free RSS Feeds - No API Key Required");
   Print("Designed for: EURUSD, GBPUSD, XAUUSD, USDJPY");
   Print("Refresh every ", InpRefreshMinutes, " minutes");
   Print("══════════════════════════════════════════════════════════════");
   Print("FEAR Keywords: ", ArraySize(fearKeywords), " keywords loaded");
   Print("GREED Keywords: ", ArraySize(greedKeywords), " keywords loaded");
   Print("Buy Threshold: ", InpBuyThreshold, " | Sell Threshold: ", InpSellThreshold);
   Print("Min Keyword Matches: ", InpMinKeywordMatches);
   Print("Trend Filter: ", InpUseTrendFilter ? "ON" : "OFF");
   Print("Max Concurrent Orders: ", InpMaxConcurrentOrders);
   Print("");

   FetchNewsAndAnalyze();
   lastNewsFetch = TimeCurrent();
   currentDay = TimeCurrent() / 86400;
   dailyTrades = 0;

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| COUNT CONCURRENT POSITIONS                                       |
//+------------------------------------------------------------------+
int CountConcurrentPositions()
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0)
      {
         if(PositionGetString(POSITION_SYMBOL) == _Symbol && 
            PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
         {
            count++;
         }
      }
   }
   return count;
}

//+------------------------------------------------------------------+
//| PARSE KEYWORDS                                                   |
//+------------------------------------------------------------------+
void ParseKeywords(string input_str, string &output[])
{
   string temp[];
   int count = StringSplit(input_str, ',', temp);
   ArrayResize(output, count);

   for(int i = 0; i < count; i++)
   {
      string s = temp[i];
      StringTrimLeft(s);
      StringTrimRight(s);
      s = ToLower(s);
      output[i] = s;
   }
}

//+------------------------------------------------------------------+
//| MAIN ONTICK                                                      |
//+------------------------------------------------------------------+
void OnTick()
{
   datetime today = TimeCurrent() / 86400;
   if(today != currentDay)
   {
      currentDay = today;
      dailyTrades = 0;
      Print("New trading day started");
   }

   // Check limits
   if(dailyTrades >= InpMaxDailyTrades) return;
   if(CountConcurrentPositions() >= InpMaxConcurrentOrders) return;

   if(TimeCurrent() - lastNewsFetch >= InpRefreshMinutes * 60)
   {
      FetchNewsAndAnalyze();
      lastNewsFetch = TimeCurrent();
   }

   int signal = GetSentimentSignal();
   if(signal != 0) ExecuteTrade(signal);
}

//+------------------------------------------------------------------+
//| FETCH NEWS FROM YAHOO FINANCE RSS - 7 PARAMETER VERSION          |
//+------------------------------------------------------------------+
string FetchYahooRSS(string url)
{
   char post[];
   char result[];
   string result_headers;

   ArrayResize(post, 0);
   ResetLastError();

   Print("Fetching RSS from: ", url);

   int res = WebRequest("GET", url, "", 10000, post, result, result_headers);

   if(res == -1)
   {
      Print("WebRequest failed for: ", url, " | Error: ", GetLastError());
      if(GetLastError() == 4014)
         Print("Enable WebRequest: Tools > Options > Expert Advisors > Allow WebRequest");
      return "";
   }

   if(res != 200)
   {
      Print("HTTP Error: ", res, " for URL: ", url);
      return "";
   }

   string data = CharArrayToString(result);
   Print("Received ", StringLen(data), " bytes from: ", url);
   return data;
}

//+------------------------------------------------------------------+
//| FETCH AND COMBINE ALL RSS FEEDS                                  |
//+------------------------------------------------------------------+
string FetchAllYahooNews()
{
   string allData = "";
   string data = "";
   
   data = FetchYahooRSS(InpNewsURL1);
   if(data != "") allData = allData + data;
   
   data = FetchYahooRSS(InpNewsURL2);
   if(data != "") allData = allData + data;
   
   data = FetchYahooRSS(InpNewsURL3);
   if(data != "") allData = allData + data;
   
   return allData;
}

//+------------------------------------------------------------------+
//| FETCH NEWS AND ANALYZE SENTIMENT - IMPROVED SENSITIVITY          |
//+------------------------------------------------------------------+
void FetchNewsAndAnalyze()
{
   Print("Fetching Yahoo Finance news...");
   string response = FetchAllYahooNews();

   if(response == "")
   {
      Print("Failed to fetch news from all RSS feeds");
      return;
   }

   fearMatchCount = 0;
   greedMatchCount = 0;
   int articlesAnalyzed = 0;
   
   int titlePos = 0;
   int articlesChecked = 0;
   
   while(titlePos >= 0 && articlesChecked < InpMaxArticles)
   {
      titlePos = StringFind(response, "<title>", titlePos);
      if(titlePos < 0) break;
      
      titlePos = titlePos + 7;
      
      int endPos = StringFind(response, "</title>", titlePos);
      if(endPos < 0) break;
      
      string title = StringSubstr(response, titlePos, endPos - titlePos);
      
      if(StringFind(title, "Yahoo") >= 0 || StringFind(title, "RSS") >= 0 || StringLen(title) < 5)
      {
         titlePos = endPos;
         articlesChecked++;
         continue;
      }
      
      title = ReplaceString(title, "&amp;", "&");
      title = ReplaceString(title, "&lt;", "<");
      title = ReplaceString(title, "&gt;", ">");
      title = ReplaceString(title, "&quot;", "\"");
      title = ReplaceString(title, "&#39;", "'");
      title = ReplaceString(title, "&#x2F;", "/");
      
      string lowerTitle = ToLower(title);
      bool isForex = false;
      
      string forexKeywords[20];
      int forexCount = StringSplit(InpForexSearch, ',', forexKeywords);
      
      for(int i = 0; i < forexCount; i++)
      {
         string kw = forexKeywords[i];
         StringTrimLeft(kw);
         StringTrimRight(kw);
         if(StringFind(lowerTitle, kw) >= 0)
         {
            isForex = true;
            break;
         }
      }
      
      if(isForex && StringLen(title) > 10 && StringLen(title) < 500)
      {
         AnalyzeHeadline(title);
         articlesAnalyzed++;
      }
      
      articlesChecked++;
      titlePos = endPos;
   }
   
   // IMPROVED SENTIMENT CALCULATION - MORE SENSITIVE
   int totalMatches = fearMatchCount + greedMatchCount;
   
   if(totalMatches > 0)
   {
      // Calculate raw sentiment (-1 to +1)
      double rawSentiment = (greedMatchCount - fearMatchCount) / (double)totalMatches;
      
      // Apply sensitivity multiplier to make small differences count
      double sensitivity = MathMin(1.5, 1.0 + (1.0 / (totalMatches + 1)));
      
      currentSentiment = rawSentiment * sensitivity;
      
      // Clamp to -1 to +1 range
      if(currentSentiment > 1.0) currentSentiment = 1.0;
      if(currentSentiment < -1.0) currentSentiment = -1.0;
   }
   else
   {
      currentSentiment = 0;
   }
   
   Print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");
   Print("NEWS SENTIMENT UPDATE - ", TimeToString(TimeCurrent()));
   Print("Source: Yahoo Finance");
   Print("Articles Analyzed: ", articlesAnalyzed);
   Print("Fear Keywords Found: ", fearMatchCount);
   Print("Greed Keywords Found: ", greedMatchCount);
   Print("Raw Sentiment: ", DoubleToString((greedMatchCount - fearMatchCount) / (double)MathMax(1, totalMatches), 2));
   Print("Adjusted Sentiment: ", DoubleToString(currentSentiment, 2), " (-1=Fear, +1=Greed)");
   Print("Current Open Positions: ", CountConcurrentPositions(), "/", InpMaxConcurrentOrders);
   Print("Daily Trades Used: ", dailyTrades, "/", InpMaxDailyTrades);
   
   if(currentSentiment <= InpBuyThreshold)
      Print("SIGNAL: EXTREME FEAR -> Contrarian BUY (Safe havens: Gold, USD, JPY)");
   else if(currentSentiment >= InpSellThreshold)
      Print("SIGNAL: EXTREME GREED -> Contrarian SELL (Risk currencies: EUR, GBP, AUD)");
   else
      Print("SIGNAL: NEUTRAL - No trade");
   
   Print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");
}

//+------------------------------------------------------------------+
//| ANALYZE HEADLINE                                                 |
//+------------------------------------------------------------------+
void AnalyzeHeadline(string headline)
{
   string lowerHeadline = ToLower(headline);
   
   for(int i = 0; i < ArraySize(fearKeywords); i++)
   {
      if(StringFind(lowerHeadline, fearKeywords[i]) >= 0)
      {
         fearMatchCount++;
         Print("FEAR: '", fearKeywords[i], "' in: ", headline);
         break;
      }
   }
   
   for(int i = 0; i < ArraySize(greedKeywords); i++)
   {
      if(StringFind(lowerHeadline, greedKeywords[i]) >= 0)
      {
         greedMatchCount++;
         Print("GREED: '", greedKeywords[i], "' in: ", headline);
         break;
      }
   }
}

//+------------------------------------------------------------------+
//| GET TRADING SIGNAL                                               |
//+------------------------------------------------------------------+
int GetSentimentSignal()
{
   if(fearMatchCount + greedMatchCount < InpMinKeywordMatches) return 0;
   
   double atrBuf[1], trendBuf[1];
   if(CopyBuffer(atrHandle, 0, 1, 1, atrBuf) < 1) return 0;
   if(CopyBuffer(trendHandle, 0, 1, 1, trendBuf) < 1) return 0;
   
   double currentPrice = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double trendEMA = trendBuf[0];
   bool uptrend = (currentPrice > trendEMA);
   bool downtrend = (currentPrice < trendEMA);
   
   // CONTRARIAN SIGNAL LOGIC FOR FOREX/GOLD:
   // FEAR = BUY safe havens (Gold, USD, JPY)
   // GREED = SELL risk currencies (EUR, GBP, AUD)
   
   if(currentSentiment <= InpBuyThreshold)
   {
      if(!InpUseTrendFilter || (InpUseTrendFilter && uptrend))
      {
         Print("TRADE SIGNAL: BUY (Fear = ", DoubleToString(currentSentiment, 2), ")");
         Print("Reason: Market fear drives money into safe havens");
         return 1;
      }
   }
   else if(currentSentiment >= InpSellThreshold)
   {
      if(!InpUseTrendFilter || (InpUseTrendFilter && downtrend))
      {
         Print("TRADE SIGNAL: SELL (Greed = ", DoubleToString(currentSentiment, 2), ")");
         Print("Reason: Market greed drives money into risk assets");
         return -1;
      }
   }
   return 0;
}

//+------------------------------------------------------------------+
//| EXECUTE TRADE                                                    |
//+------------------------------------------------------------------+
void ExecuteTrade(int signal)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return;
   
   double atrBuf[1];
   if(CopyBuffer(atrHandle, 0, 1, 1, atrBuf) < 1) return;
   double atr = atrBuf[0];
   
   double slDistance = atr * InpATRMultiplierSL;
   double tpDistance = atr * InpATRMultiplierTP;
   
   double accountBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   double riskAmount = accountBalance * (InpRiskPercent / 100.0);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   
   if(tickSize == 0 || tickValue == 0) return;
   
   double slPoints = slDistance / tickSize;
   double lotSize = riskAmount / (slPoints * tickValue);
   
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   
   if(lotSize < minLot) lotSize = minLot;
   if(lotSize > maxLot) lotSize = maxLot;
   if(lotStep > 0) lotSize = MathRound(lotSize / lotStep) * lotStep;
   
   // Scale lot size when multiple positions open
   int openPositions = CountConcurrentPositions();
   if(openPositions > 0)
   {
      lotSize = lotSize * (1.0 / (openPositions + 1));
      if(lotSize < minLot) lotSize = minLot;
   }
   
   double sl, tp;
   bool success = false;
   
   if(signal == 1)  // BUY (Fear = safe havens)
   {
      sl = tick.ask - slDistance;
      tp = tick.ask + tpDistance;
      success = trade.Buy(lotSize, _Symbol, 0, sl, tp, "NEWS_FEAR_BUY");
   }
   else if(signal == -1)  // SELL (Greed = risk assets)
   {
      sl = tick.bid + slDistance;
      tp = tick.bid - tpDistance;
      success = trade.Sell(lotSize, _Symbol, 0, sl, tp, "NEWS_GREED_SELL");
   }
   
   if(success)
   {
      Print("═══ ORDER EXECUTED SUCCESSFULLY ═══");
      Print("Signal: ", signal == 1 ? "BUY" : "SELL");
      Print("Sentiment Score: ", DoubleToString(currentSentiment, 2));
      Print("Fear/Greed: ", fearMatchCount, "/", greedMatchCount);
      Print("Lot Size: ", lotSize);
      Print("SL Distance: ", slDistance, " | TP Distance: ", tpDistance);
      Print("Open Positions: ", CountConcurrentPositions(), "/", InpMaxConcurrentOrders);
      Print("Daily Trades: ", dailyTrades + 1, "/", InpMaxDailyTrades);
      Print("══════════════════════════════════");
      dailyTrades++;
   }
   else
   {
      Print("Order failed | Error: ", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| HELPER: String to lowercase                                      |
//+------------------------------------------------------------------+
string ToLower(string str)
{
   string result = "";
   for(int i = 0; i < StringLen(str); i++)
   {
      ushort ch = StringGetCharacter(str, i);
      if(ch >= 65 && ch <= 90)
         ch = ch + 32;
      result = result + CharToString(ch);
   }
   return result;
}

//+------------------------------------------------------------------+
//| HELPER: String replace all                                       |
//+------------------------------------------------------------------+
string ReplaceString(string str, string find, string replace)
{
   int pos = 0;
   int findLen = StringLen(find);
   
   while((pos = StringFind(str, find, pos)) >= 0)
   {
      str = StringSubstr(str, 0, pos) + replace + StringSubstr(str, pos + findLen);
      pos = pos + StringLen(replace);
   }
   return str;
}

//+------------------------------------------------------------------+
//| DEINITIALIZATION                                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(atrHandle != INVALID_HANDLE) IndicatorRelease(atrHandle);
   if(trendHandle != INVALID_HANDLE) IndicatorRelease(trendHandle);
   
   Print("══════════════════════════════════════════════════════════════");
   Print("FOREX & GOLD NEWS EA SHUTDOWN");
   Print("Trades today: ", dailyTrades);
   Print("══════════════════════════════════════════════════════════════");
}
//+------------------------------------------------------------------+
