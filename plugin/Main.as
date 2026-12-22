enum Region { World, Continent, GameDefault }
[Setting name="Main and in-race leaderboards (next load)"]
Region DefaultRegion = Region::World;
[Setting name="Start campaign map rankings at World"]
bool WorldMaps = true;
uint64 nextScan=0;
uint64 changedAt=0;
int state=-1;
bool handled=false;
uint64 discoverAt=0, retryAt=0;
string card="", previousRank="";
uint attempts=0;
bool done=false, primed=false, checked=false;
CGameUILayer@ relay;

CGameUILayer@ race;
CGameUILayer@ mainBoard;
CGameUILayer@ mapBoard;

void ApplyRace(CGameUILayer@ l) {
    if(l is null || l is race || l is mainBoard || l is mapBoard) return;
    string xml=l.ManialinkPageUtf8;
    if(xml.Length<10000) return;
    string init="G_ZonePlayerFocus = G_PlayerZones.count-1;";
    if(xml.Contains("MenuButtons_ZonePrev") && xml.Contains("G_ZonePlayerFocus") && xml.Contains("SendWorldRecord_ZoneFocus")){
        @race=l;
        if(DefaultRegion==Region::GameDefault || xml.Split(init).Length!=2) return;
        string set="G_ZonePlayerFocus = 0;";
        if(DefaultRegion==Region::Continent) set+=" if(G_PlayerZones.count > 1) G_ZonePlayerFocus = 1;";
        l.ManialinkPage=xml.Replace(init,set+" /* WorldFirst */");
    }
}
void Main(){
    
    while(true){
        sleep(75);
        auto app=cast<CGameManiaPlanet>(GetApp());
        auto pg=app.CurrentPlayground;
        if(pg is null && app.MenuManager !is null) Menus(app.MenuManager.MenuCustom_CurrentManiaApp);
        if(pg is null){ @race=null; nextScan=0; continue; }
        state=-1;
        if(app.PlaygroundScript is null || app.PlaygroundScript.UIManager is null) continue;
        auto mgr=app.PlaygroundScript.UIManager;
        // The UI manager owns the live layer. UIConfigs contains a separate copy.
        if(race is null && mgr.UILayers.Length > 0) {
            if(Time::Now < nextScan) continue;
            nextScan=Time::Now+250;
            for(uint i=0;i<mgr.UILayers.Length;i++){
                ApplyRace(mgr.UILayers[i]);
                if(race !is null) break;
            }
        }
    }
}
// Keep the two live title pages intact. Restarting them breaks Solo navigation.
void Send(CGameManiaAppTitle@ m, const string &in code) {
    if(relay is null) @relay=m.UILayerCreate();
    if(relay is null)return;
    relay.ManialinkPage="<manialink name=\"TM2WorldFirstRelay\" version=\"3\"><script><!--\nmain(){ yield; "+code+" } // "+Time::Now+"\n--></script></manialink>";
    relay.IsVisible=true;

}

void Discover(CGameManiaAppTitle@ m){
    @mainBoard=null; @mapBoard=null; @relay=null;
    for(uint i=0;i<m.UILayers.Length;i++){
        auto l=m.UILayers[i];
        if(l is null)continue;
        string xml=l.ManialinkPageUtf8;
        if(xml.StartsWith("<manialink name=\"TM2WorldFirstRelay\"")) @relay=l;
        else if(xml.Contains("Solo_PageUp") && xml.Contains("Label_ZoneRank")) @mapBoard=l;
        else if(xml.Contains("GetPlayerInfo") && xml.Contains("Label_PlayerZone") && xml.Contains("G_ZonePlayerFocus")) @mainBoard=l;
    }
    if(mainBoard !is null && mapBoard !is null)print("Solo leaderboards detected");
}

string GridRequest(const string &in path){
    // The first nonempty component is World. Each descendant adds one step.
    auto parts=path.Split("|");
    bool root=false;
    string code="SendCustomEvent(\"Solo_GetRanking\", [\"0\"]); ";
    for(uint j=0;j<parts.Length;j++){
        if(parts[j].Length==0)continue;
        if(root)code+="yield; SendCustomEvent(\"Solo_PageUp\", [\"0\"]); ";
        root=true;
    }
    return code;
}

void PrimeGrid(CGameManiaAppTitle@ m){
    string path=m.LocalUser.ZonePath;
    Send(m,GridRequest(path));
}
void CheckCard(CGameManiaAppTitle@ m){
    auto page=mapBoard.LocalPage;
    if(page is null)return;
    auto info=page.GetFirstChild("Frame_CardInfo");
    auto title=cast<CGameManialinkLabel>(page.GetFirstChild("MediaCardDisplayer_MediaNameLabel"));
    auto arrow=page.GetFirstChild("Quad_ZoneNext");
    auto rank=cast<CGameManialinkLabel>(page.GetFirstChild("Label_ZoneRank"));
    if(info is null || !info.Visible || title is null || arrow is null || rank is null){card="";return;}
    string name=title.Value;
    if(name.Length==0)return;
    if(name!=card){
        card=name; previousRank=""; attempts=0; done=false; retryAt=Time::Now+180;

    }
    if(done)return;
    string zone=rank.Value;
    // Ignore unfinished results. A slow reply should not consume the retry budget.
    if(zone.EndsWith("..."))return;
    if(previousRank!=zone){
        if(previousRank!="")retryAt=Time::Now+125;
        previousRank=zone; attempts=0;
    }
    if(Time::Now<retryAt)return;
    if(!arrow.Visible && zone.Length>0 && zone!="00:00,00"){
        if(Time::Now<retryAt+500)return;
        print("Map "+name+" "+zone);
        done=true;return;
    }
    // Bound retries per unchanged result, never the number of regions.
    if(!arrow.Visible || attempts>=5)return;
    // Match the visible card to the grid. Its index restarts for each series.
    for(uint i=0;i<15;i++){
        auto frame=cast<CGameManialinkFrame>(page.GetFirstChild("TwoDArrayCardBuilder_CardInstance-"+i));
        if(frame is null)continue;
        auto label=cast<CGameManialinkLabel>(frame.GetFirstChild("Label_Card"));
        if(label is null || string(label.Value)!=name)continue;
        if(attempts==0)print("Advancing "+name+" from "+zone);
        Send(m,"SendCustomEvent(\"Solo_PageUp\", [\""+i+"\"]);");
        attempts++; retryAt=Time::Now+2300;return;
    }
    retryAt=Time::Now+250;
}

CGameManiaAppTitle@ owner;
uint layerCount=0;
void Menus(CGameManiaAppTitle@ m){
    if(m is null || m.LocalUser is null)return;
    if(m !is owner || layerCount!=m.UILayers.Length || ((mainBoard is null || mapBoard is null) && Time::Now>=discoverAt)){
        if(m !is owner){ @owner=m; state=-1; primed=false; }
        layerCount=m.UILayers.Length; discoverAt=Time::Now+1500;
        Discover(m);
    }
    bool ranking=mainBoard !is null && mainBoard.IsVisible;
    bool grid=mapBoard !is null && mapBoard.IsVisible;
    int active=ranking==grid ? 0 : (ranking ? 1 : 2);
    if(active!=state){state=active; changedAt=Time::Now; handled=false; checked=false; card="";}
    if(state==2 && WorldMaps){
        CheckCard(m);
        if(!primed && Time::Now-changedAt>=150 && mapBoard.LocalPage !is null){
            auto info=mapBoard.LocalPage.GetFirstChild("Frame_CardInfo");
            if(info !is null){
                primed=true;
                if(!info.Visible && card=="")PrimeGrid(m);
            }
        }
    }
    if(state==1 && handled && !checked && Time::Now-changedAt>=1200 && mainBoard.LocalPage !is null){
        auto label=cast<CGameManialinkLabel>(mainBoard.LocalPage.GetFirstChild("Label_PlayerZone"));
        if(label !is null){print("Ranking "+string(label.Value)); checked=true;}
    }
    if(state==1 && !handled && Time::Now-changedAt>=225 && DefaultRegion!=Region::GameDefault){
        string focus=DefaultRegion==Region::World?"0":"1";
        Send(m,"SendCustomEvent(\"GetPlayerInfo\", [\""+focus+"\"]);");
        handled=true;
    }
}

