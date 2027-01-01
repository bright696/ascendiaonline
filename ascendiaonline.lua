-- ============================================================================
-- ExiumHub | [🎄XMAS] Ascendia Online (PlaceId: 99739404483021)
-- Safe Design:
--   - Zero ScriptContext errors (SessionAuditClient monitors Errors count)
--   - Never calls honeypot trap remotes (GiveCrowns/DupeItem/AdminSpawnItem/SetLevel/UnlockAllSkills/AddMarks)
--   - Respects HitboxController.ValidateRequest bounds (AoE <= 28 studs)
--   - Full Mob & Boss ESP matching Player ESP + Multi-Select Entity Filter Dropdown
-- ============================================================================

if not game:IsLoaded() then
    pcall(function() game.Loaded:Wait() end)
end

local Players = cloneref and cloneref(game:GetService("Players")) or game:GetService("Players")
local ReplicatedStorage = cloneref and cloneref(game:GetService("ReplicatedStorage")) or game:GetService("ReplicatedStorage")
local RunService = cloneref and cloneref(game:GetService("RunService")) or game:GetService("RunService")
local UserInputService = cloneref and cloneref(game:GetService("UserInputService")) or game:GetService("UserInputService")
local Lighting = cloneref and cloneref(game:GetService("Lighting")) or game:GetService("Lighting")
local Workspace = cloneref and cloneref(game:GetService("Workspace")) or game:GetService("Workspace")
local PathfindingService = cloneref and cloneref(game:GetService("PathfindingService")) or game:GetService("PathfindingService")
local LocalizationService = cloneref and cloneref(game:GetService("LocalizationService")) or game:GetService("LocalizationService")
local VirtualUser = cloneref and cloneref(game:GetService("VirtualUser")) or game:GetService("VirtualUser")
local HttpService = cloneref and cloneref(game:GetService("HttpService")) or game:GetService("HttpService")
local Stats = cloneref and cloneref(game:GetService("Stats")) or game:GetService("Stats")

local LocalPlayer = Players.LocalPlayer or Players.PlayerAdded:Wait()

-- ============================================================================
-- CLEANUP / GENERATION GUARD
-- ============================================================================
local GENV = (getgenv and type(getgenv) == "function") and getgenv() or _G
if type(GENV.__ExiumAscendiaCleanup) == "function" then
    pcall(GENV.__ExiumAscendiaCleanup)
end

GENV.__ExiumAscendiaGen = (GENV.__ExiumAscendiaGen or 0) + 1
local GEN = GENV.__ExiumAscendiaGen
local cleanups = {}
local drawings = {}
local entityHighlights = {} -- keyed by Player or Mob Model

local atmObj = Lighting:FindFirstChildOfClass("Atmosphere")
local origLighting = {
    ClockTime = Lighting.ClockTime,
    Brightness = Lighting.Brightness,
    GlobalShadows = Lighting.GlobalShadows,
    Ambient = Lighting.Ambient,
    OutdoorAmbient = Lighting.OutdoorAmbient,
    FogEnd = Lighting.FogEnd,
    FogStart = Lighting.FogStart,
    AtmDensity = atmObj and atmObj.Density or 0.3,
    AtmHaze = atmObj and atmObj.Haze or 1.0,
}

local origTerrainDec = true
pcall(function() origTerrainDec = Workspace.Terrain.Decoration end)

local function setTerrainGrass(enabled)
    pcall(function()
        if typeof(sethiddenproperty) == "function" then
            sethiddenproperty(Workspace.Terrain, "Decoration", enabled)
        else
            Workspace.Terrain.Decoration = enabled
        end
    end)
end

local origGrassHidden = {}
local function applyGrassRemoval(hide)
    setTerrainGrass(not hide)
    local gw = Workspace:FindFirstChild("GrassWake")
    if gw then
        for _, d in ipairs(gw:GetDescendants()) do
            if d:IsA("BasePart") then
                if hide then
                    if origGrassHidden[d] == nil then
                        origGrassHidden[d] = d.LocalTransparencyModifier
                    end
                    d.LocalTransparencyModifier = 1
                elseif origGrassHidden[d] ~= nil then
                    d.LocalTransparencyModifier = origGrassHidden[d]
                    origGrassHidden[d] = nil
                end
            end
        end
    end
end

local function alive()
    return GENV.__ExiumAscendiaGen == GEN
end

local function onCleanup(fn)
    table.insert(cleanups, fn)
end

local function trackConn(conn)
    onCleanup(function()
        pcall(function()
            if type(conn) == "function" then
                conn()
            elseif typeof(conn) == "RBXScriptConnection" or (type(conn) == "table" and conn.Disconnect) then
                conn:Disconnect()
            end
        end)
    end)
    return conn
end

local function newDrawing(className)
    if typeof(Drawing) ~= "table" and typeof(Drawing) ~= "function" then
        return nil
    end
    local ok, obj = pcall(Drawing.new, className)
    if ok and obj then
        obj.Visible = false
        table.insert(drawings, obj)
        return obj
    end
    return nil
end

-- ============================================================================
-- EXIUMHUB UI LIBRARY
-- ============================================================================
local function safeHttpGet(url, tries)
    local req = (type(request) == "function" and request)
        or (type(http_request) == "function" and http_request)
        or (type(syn) == "table" and type(syn.request) == "function" and syn.request)
        or (type(http) == "table" and type(http.request) == "function" and http.request)
        or nil
    local attempts = tries or 3
    for i = 1, attempts do
        if req then
            local ok, res = pcall(req, {
                Url = url,
                Method = "GET",
                Headers = {
                    ["Accept"] = "*/*",
                    ["User-Agent"] = "ExiumHub-Client",
                    ["Accept-Encoding"] = "identity",
                },
            })
            if ok and type(res) == "table" and type(res.Body) == "string" and #res.Body > 0 then
                local code = tonumber(res.StatusCode or res.Status) or 200
                if code >= 200 and code < 300 then
                    return res.Body
                end
            end
        end
        local ok2, body = pcall(function()
            return game:HttpGet(url)
        end)
        if ok2 and type(body) == "string" and #body > 0 then
            return body
        end
        if i < attempts then
            task.wait(0.35 * i)
        end
    end
    return nil
end

local function loadRemoteLua(url, label)
    local body = safeHttpGet(url, 3)
    if type(body) ~= "string" or #body == 0 then
        error("[ExiumHub] Failed to fetch " .. tostring(label or url))
    end
    local fn, compileErr = loadstring(body)
    if type(fn) ~= "function" then
        error("[ExiumHub] Failed to compile " .. tostring(label or url) .. ": " .. tostring(compileErr))
    end
    return fn()
end

local REF = _G.EXIUM_REF
if not REF or REF == "" then
    REF = "main"
    pcall(function()
        local raw = safeHttpGet("https://api.github.com/repos/bright696/ExiumHub-UI/commits/main", 2)
        if type(raw) == "string" and #raw > 0 then
            local data = HttpService:JSONDecode(raw)
            if type(data) == "table" and type(data.sha) == "string" and #data.sha >= 7 then
                REF = data.sha
            end
        end
    end)
end

local REPO = "https://raw.githubusercontent.com/bright696/ExiumHub-UI/" .. tostring(REF) .. "/"
local Library = loadRemoteLua(REPO .. "Library.lua", "Library.lua")
local ThemeManager = loadRemoteLua(REPO .. "addons/ThemeManager.lua", "addons/ThemeManager.lua")
local SaveManager = loadRemoteLua(REPO .. "addons/SaveManager.lua", "addons/SaveManager.lua")

local Toggles = Library.Toggles
local Options = Library.Options

Library:SetWatermarkVisibility(true)
Library:SetKeybindListVisibility(false)
Library:SetQuickDockVisibility(true)

-- ============================================================================
-- MULTI-LANGUAGE LOCALIZATION (EN / TR / ID / DE / PT / FR)
-- ============================================================================
local LANG_OPTIONS = { "English", "Türkçe", "Indonesian", "German", "Portuguese", "French" }
local LANG_TO_CODE = {
    English = "EN",
    ["Türkçe"] = "TR",
    Indonesian = "ID",
    German = "DE",
    Portuguese = "PT",
    French = "FR",
}
local CODE_TO_LANG = {
    EN = "English",
    TR = "Türkçe",
    ID = "Indonesian",
    DE = "German",
    PT = "Portuguese",
    FR = "French",
}

local function detectInitialLanguageCode()
    local prefixMap = {
        en = "EN",
        tr = "TR",
        id = "ID",
        ["in"] = "ID",
        de = "DE",
        pt = "PT",
        fr = "FR",
    }
    local function matchLocale(loc)
        if type(loc) ~= "string" or loc == "" then return nil end
        local pref = string.lower(loc):match("^([a-z]+)")
        return pref and prefixMap[pref] or nil
    end
    local rblxLoc, sysLoc = nil, nil
    pcall(function()
        rblxLoc = LocalizationService.RobloxLocaleId
        sysLoc = LocalizationService.SystemLocaleId
    end)
    return matchLocale(rblxLoc) or matchLocale(sysLoc) or "EN"
end

local currentLang = detectInitialLanguageCode()
local defaultLangOption = CODE_TO_LANG[currentLang] or "English"
local I18N = { EN = {}, TR = {}, ID = {}, DE = {}, PT = {}, FR = {} }
local uiBindList = {}

local function L(key, en, trS, id, de, pt, fr)
    I18N.EN[key] = en
    I18N.TR[key] = trS
    I18N.ID[key] = id
    I18N.DE[key] = de
    I18N.PT[key] = pt
    I18N.FR[key] = fr
end

local function tr(key, ...)
    local dict = I18N[currentLang] or I18N.EN
    local s = dict[key] or I18N.EN[key] or tostring(key)
    if select("#", ...) > 0 then
        local ok, fmt = pcall(string.format, s, ...)
        if ok then return fmt end
    end
    return s
end

local function tipFn(key)
    return function()
        return tr(key)
    end
end

local function bindText(kind, obj, key, extra)
    if obj then
        table.insert(uiBindList, { kind = kind, obj = obj, key = key, extra = extra })
    end
    return obj
end

-- Tabs & Sections
L("secOverview", "OVERVIEW", "GENEL BAKIŞ", "RINGKASAN", "ÜBERSICHT", "VISÃO GERAL", "APERÇU")
L("tabDashboard", "Dashboard", "Ana Panel", "Dasbor", "Dashboard", "Painel", "Tableau")
L("secCombatFarm", "COMBAT & FARM", "SAVAŞ & FARM", "PERTARUNGAN & FARM", "KAMPF & FARM", "COMBATE & FARM", "COMBAT & FARM")
L("tabCombat", "Combat & Farm", "Savaş & Farm", "Pertarungan & Farm", "Kampf & Farm", "Combate & Farm", "Combat & Farm")
L("tabWorld", "World & Teleports", "Dünya & Işınlanma", "Dunia & Teleport", "Welt & Teleports", "Mundo & Teleportes", "Monde & Téléports")
L("secMovement", "MOVEMENT", "HAREKET", "GERAKAN", "BEWEGUNG", "MOVIMENTO", "MOUVEMENT")
L("tabMovement", "Movement", "Hareket", "Gerakan", "Bewegung", "Movimento", "Mouvement")
L("secVisuals", "VISUALS", "GÖRSELLER", "VISUAL", "VISUELLES", "VISUAIS", "VISUELS")
L("tabVisuals", "Visuals", "Görseller", "Visual", "Visuelles", "Visuais", "Visuels")
L("secSystem", "SYSTEM", "SİSTEM", "SISTEM", "SYSTEM", "SISTEMA", "SYSTÈME")
L("tabSettings", "Settings", "Ayarlar", "Pengaturan", "Einstellungen", "Configurações", "Paramètres")

-- Dashboard
L("gbGames", "ExiumHub Active Games Showcase", "ExiumHub Aktif Oyun Vitrini", "Daftar Game Aktif ExiumHub", "ExiumHub Aktive Spiele", "Jogos Ativos ExiumHub", "Jeux Actifs ExiumHub")
L("gbAccount", "Account & Live Telemetry", "Hesap & Canlı Telemetri", "Akun & Telemetri Langsung", "Konto & Live-Telemetrie", "Conta & Telemetria ao Vivo", "Compte & Télémétrie en Direct")
L("statFps", "Client FPS", "İstemci FPS", "FPS Klien", "Client-FPS", "FPS do Cliente", "FPS Client")
L("statPing", "Network Ping", "Ağ Ping", "Ping Jaringan", "Netzwerk-Ping", "Ping de Rede", "Ping Réseau")
L("statMobs", "Alive Mobs", "Canlı Moblar", "Mob Hidup", "Lebende Mobs", "Mobs Vivos", "Mobs Vivants")
L("statUptime", "Session Uptime", "Oturum Süresi", "Waktu Aktif Sesi", "Sitzungsdauer", "Tempo de Sessão", "Durée de Session")
L("progFps", "FPS Stability", "FPS Kararlılığı", "Stabilitas FPS", "FPS-Stabilität", "Estabilidade de FPS", "Stabilité FPS")
L("gbCommunity", "Community", "Topluluk", "Komunitas", "Community", "Comunidade", "Communauté")
L("gbQuick", "Quick Controls", "Hızlı Kontroller", "Kontrol Cepat", "Schnellsteuerung", "Controles Rápidos", "Contrôles Rapides")
L("ddLang", "Language / Dil", "Dil / Language", "Bahasa / Language", "Sprache / Language", "Idioma / Language", "Langue / Language")
L("segTheme", "Theme", "Tema", "Tema", "Theme", "Tema", "Thème")
L("gbBossTimers", "Live Boss Respawn Timers", "Canlı Boss Doğuş Sayaçları", "Timer Respawn Boss Langsung", "Live-Boss-Respawn-Timer", "Temporizadores de Boss ao Vivo", "Chronos de Boss en Direct")

-- Combat & Farm
L("gbAura", "Kill Aura & Auto Combat", "Kill Aura & Otomatik Savaş", "Kill Aura & Pertarungan Otomatis", "Kill Aura & Auto-Kampf", "Kill Aura & Combate Automático", "Kill Aura & Combat Auto")
L("togKillAura", "Kill Aura (Safe / Rage) [Risky]", "Kill Aura (Safe / Rage) [Risky]", "Kill Aura (Safe / Rage) [Risky]", "Kill Aura (Safe / Rage) [Risky]", "Kill Aura (Safe / Rage) [Risky]", "Kill Aura (Safe / Rage) [Risky]")
L("tipKillAura", "Safe: Hits only targets in front within max 25 studs. Rage: 360° up to 28 studs.", "Safe: Sadece önündeki hedeflere max 25 stud menzilden vurur. Rage: 360° ve 28 stud.", "Safe: Hanya menyerang target di depan maks 25 stud. Rage: 360° hingga 28 stud.", "Safe: Trifft nur Ziele vor dir bis max. 25 Studs. Rage: 360° bis 28 Studs.", "Safe: Atinge apenas alvos à frente até 25 studs. Rage: 360° até 28 studs.", "Safe : Frappe uniquement les cibles devant vous (max 25 studs). Rage : 360° jusqu'à 28 studs.")
L("ddKillAuraStyle", "Kill Aura Mode", "Kill Aura Modu", "Mode Kill Aura", "Kill Aura Modus", "Modo Kill Aura", "Mode Kill Aura")
L("tipKillAuraStyle", "Safe: Front cone (max 25 studs) + continuously faces target for native AutoM1. Rage: 360° (28 studs) direct swings & locks game AutoM1.", "Safe: Ön açı (max 25 stud) + native Auto M1 için sürekli moba bakar. Rage: 360° (28 stud) direkt vurur, oyunun Auto M1'ini kilitler.", "Safe: Sudut depan (maks 25 stud) + terus menghadap target untuk Auto M1. Rage: 360° (28 stud) serang langsung & kunci Auto M1.", "Safe: Frontkegel (max. 25 Studs) + schaut Ziel ständig an. Rage: 360° (28 Studs) direkte Schläge & sperrt Spiel-AutoM1.", "Safe: Cone frontal (máx 25 studs) + mira continuamente no alvo. Rage: 360° (28 studs) ataque direto e bloqueia AutoM1.", "Safe : Cône avant (max 25 studs) + regarde la cible en continu. Rage : 360° (28 studs) frappe directe et verrouille AutoM1.")
L("slKillAuraRange", "Kill Aura Range (studs)", "Kill Aura Menzili (studs)", "Jangkauan Kill Aura (studs)", "Kill Aura Reichweite (Studs)", "Alcance Kill Aura (studs)", "Portée Kill Aura (studs)")
L("tipKillAuraRange", "When Safe mode is active, range is automatically capped at 25 studs.", "Safe mod seçiliyse değer 25 stud üstüne çıksa bile 25 stud ile sınırlandırılır.", "Saat mode Safe aktif, jangkauan otomatis dibatasi maksimal 25 stud.", "Im Safe-Modus wird die Reichweite automatisch auf max. 25 Studs begrenzt.", "No modo Safe, o alcance é limitado automaticamente a no máximo 25 studs.", "En mode Safe, la portée est automatiquement limitée à 25 studs max.")
L("ddKillAuraMode", "Kill Aura Targets", "Kill Aura Hedefleri", "Target Kill Aura", "Kill Aura Ziele", "Alvos Kill Aura", "Cibles Kill Aura")
L("togAutoM1", "Auto M1 (Game Native System)", "Auto M1 (Oyunun Kendi Sistemi)", "Auto M1 (Sistem Bawaan Game)", "Auto M1 (Spiel-System)", "Auto M1 (Sistema Nativo do Jogo)", "Auto M1 (Système Natif du Jeu)")
L("tipAutoM1", "Uses the game's built-in Settings -> AutoM1 system. Locked off while Rage Kill Aura is active.", "Oyunun kendi Auto M1 ayarını (Settings -> AutoM1) kullanır. Kill Aura Rage modundayken kilitlenir.", "Menggunakan sistem bawaan game (Settings -> AutoM1). Dikunci saat Rage Kill Aura aktif.", "Nutzt das eingebaute Spielsystem (Settings -> AutoM1). Gesperrt während Rage Kill Aura aktiv ist.", "Usa o sistema nativo do jogo (Settings -> AutoM1). Bloqueado quando Kill Aura Rage está ativo.", "Utilise le système natif du jeu (Settings -> AutoM1). Verrouillé quand Kill Aura Rage est actif.")
L("togAutoSkills", "Auto Cast Skills", "Otomatik Skill Kullanımı", "Auto Pakai Skill", "Auto-Skills wirken", "Usar Skills Automaticamente", "Lancer les Skills Auto")
L("tipAutoSkills", "Automatically casts your owned skills when off cooldown.", "Bekleme süresi dolan sahip olduğun yetenekleri otomatik kullanır.", "Otomatis menggunakan skill yang dimiliki saat cooldown selesai.", "Wirkt deine verfügbaren Skills automatisch, sobald der Cooldown abgelaufen ist.", "Usa automaticamente suas skills disponíveis ao sair do cooldown.", "Lance automatiquement vos skills disponibles dès la fin du cooldown.")
L("slSkillDelay", "Skill Check Interval (s)", "Skill Kontrol Aralığı (sn)", "Interval Cek Skill (dtk)", "Skill-Prüfintervall (s)", "Intervalo de Skill (s)", "Intervalle de Skill (s)")

L("gbFarm", "Mob & Boss Auto Farm (Walk)", "Mob & Boss Auto Farm (Yürüme)", "Auto Farm Mob & Boss (Walk)", "Mob & Boss Auto Farm (Walk)", "Auto Farm Mob & Boss (Walk)", "Auto Farm Mob & Boss (Walk)")
L("togAutoFarm", "Enable Auto Farm (Walk)", "Auto Farm Aç (Walk)", "Aktifkan Auto Farm (Walk)", "Auto Farm aktivieren (Walk)", "Ativar Auto Farm (Walk)", "Activer Auto Farm (Walk)")
L("tipAutoFarm", "Walks to the target avoiding trees/obstacles, dodges attacks on foot, and fights with native Auto M1.", "Seçili mob/boss hedefine engellerden kaçarak yürür, saldırılardan yürüyerek kaçar ve oyunun Auto M1'i ile keser.", "Berjalan menuju target menghindari pohon/rintangan, menghindar serangan sambil berjalan, dan menyerang dengan Auto M1 bawaan.", "Läuft um Bäume/Hindernisse herum zum Ziel, weicht Angriffen zu Fuß aus und kämpft mit nativem Auto M1.", "Caminha até o alvo desviando de obstáculos, desvia de ataques a pé e luta com o Auto M1 nativo.", "Marche vers la cible en évitant les obstacles, esquive à pied et combat avec l'Auto M1 natif.")
L("ddFarmFilter", "Farm Target Filter", "Farm Hedef Filtresi", "Filter Target Farm", "Farm-Zielfilter", "Filtro de Alvos Farm", "Filtre des Cibles Farm")
L("ddFarmMode", "Combat Walk Mode", "Savaş Yürüme Modu", "Mode Jalan Pertarungan", "Kampf-Laufmodus", "Modo de Caminhada em Combate", "Mode de Marche en Combat")
L("slFarmDist", "Attack Distance (studs)", "Saldırı Mesafesi (studs)", "Jarak Serang (studs)", "Angriffsabstand (Studs)", "Distância de Ataque (studs)", "Distance d'Attaque (studs)")
L("slFarmMaxRange", "Max Search Range (m)", "Maksimum Arama Mesafesi (m)", "Jarak Cari Maks (m)", "Max. Suchreichweite (m)", "Alcance Máx de Busca (m)", "Portée Max de Recherche (m)")
L("togFarmAutoEquip", "Auto Equip Weapon", "Silahı Otomatik Çek", "Otomatis Pakai Senjata", "Waffe automatisch ausrüsten", "Equipar Arma Auto", "Équiper Arme Auto")
L("togFarmAvoid", "Avoid Boss Attacks & Projectiles", "Boss Saldırılarından Kaçın", "Hindari Serangan & Proyektil Boss", "Boss-Angriffen & Projektilen ausweichen", "Desviar de Ataques & Projéteis", "Esquiver Attaques & Projectiles Boss")
L("tipFarmAvoid", "Walks out of arrows, fireballs, meteors, ice breath, lasers, and AoE rings automatically.", "Ok, ateş topu, meteor, buz nefesi, lazer ve alan saldırılarından yürüyerek otomatik kaçınır.", "Berjalan menghindar dari panah, bola api, meteor, napas es, laser, dan area serangan secara otomatis.", "Weicht Pfeilen, Feuerbällen, Meteoren, Eisatem, Lasern und AoE-Ringen automatisch zu Fuß aus.", "Desvia a pé de flechas, bolas de fogo, meteoros, sopro de gelo, lasers e áreas automaticamente.", "Esquive à pied des flèches, boules de feu, météores, souffles de glace, lasers et zones.")
L("ddFarmAvoidMode", "Avoid Mode", "Kaçınma Modu", "Mode Menghindar", "Ausweichmodus", "Modo de Desvio", "Mode d'Esquive")
L("tipFarmAvoidMode", "Boss Specials: ignores basic swings and only dodges special AoEs / projectiles.", "Boss Specials: normal düz vuruşlarda kaçmaz, sadece özel AoE / mermilerden kaçar.", "Boss Specials: mengabaikan serangan biasa, hanya menghindar AoE / proyektil khusus.", "Boss Specials: ignoriert normale Schläge und weicht nur Spezial-AoEs / Projektilen aus.", "Boss Specials: ignora golpes normais e desvia apenas de AoEs / projéteis especiais.", "Boss Specials : ignore les coups normaux et esquive uniquement les AoE / projectiles spéciaux.")
L("slFarmAvoidMargin", "Avoid Safety Margin (studs)", "Kaçınma Güvenlik Payı (studs)", "Margin Aman Menghindar (studs)", "Ausweich-Sicherheitsabstand (Studs)", "Margem de Segurança (studs)", "Marge de Sécurité d'Esquive (studs)")

L("gbQuests", "Quest Automation", "Quest Otomasyonu", "Otomatisasi Quest", "Quest-Automatisierung", "Automação de Quest", "Automatisation des Quests")
L("statActiveQuests", "Active Quests", "Aktif Questler", "Quest Aktif", "Aktive Quests", "Quests Ativas", "Quests Actives")
L("togAutoQuestTake", "Auto Quest Take (<= Level, Walk)", "Otomatik Quest Al (<= Seviye, Walk)", "Ambil Quest Otomatis (<= Level, Walk)", "Auto Quest annehmen (<= Level, Walk)", "Pegar Quest Auto (<= Nível, Walk)", "Prendre Quest Auto (<= Niveau, Walk)")
L("tipAutoQuestTake", "Walks cleanly to the quest board (avoiding mobs, zero combat), takes eligible quests, then resumes.", "Seçili moda göre yürüyerek (yaratıklardan kaçınıp savaşmadan) panodan görevleri alır ve devam eder.", "Berjalan ke papan quest (menghindari mob tanpa bertarung), mengambil quest, lalu melanjutkan.", "Läuft sauber zum Quest-Brett (weicht Mobs aus, kein Kampf), nimmt Quests an und macht weiter.", "Caminha até o quadro de quests (desviando de mobs sem lutar), pega missões e continua.", "Marche jusqu'au tableau (évite les mobs sans combattre), prend les quests puis reprend.")
L("ddQuestBoardMode", "Board Visit Timing", "Panoya Gitme Zamanı", "Waktu ke Papan Quest", "Brett-Besuchszeit", "Quando Ir ao Quadro", "Fréquence au Tableau")
L("tipQuestBoardMode", "Wait Until 3 Done: finishes all active quests (0/3) before walking back. After Each Quest: walks back whenever a slot opens (< 3).", "3 Görev Bitince Git: eldeki görevler tamamen bitene kadar (0/3) gitmez. Her Görevde Git: her görev bittiğinde (< 3) gider.", "Tunggu 3 Selesai: tunggu semua quest selesai (0/3) sebelum kembali. Tiap Quest Selesai: kembali tiap ada slot kosong (< 3).", "Erst bei 3 Fertig: wartet bis alle Quests fertig sind (0/3). Nach jeder Quest: geht sobald ein Platz frei ist (< 3).", "Esperar 3 Concluídas: conclui todas (0/3) antes de voltar. A Cada Quest: volta sempre que liberar vaga (< 3).", "Attendre 3 Finies : finit toutes les quests (0/3) avant d'y aller. Après Chaque Quest : y va dès qu'une place se libère (< 3).")
L("togAutoFarmQuest", "Auto Farm Active Quests (Walk)", "Aktif Questleri Yap (Walk)", "Auto Farm Quest Aktif (Walk)", "Aktive Quests farmen (Walk)", "Auto Farm Quests Ativas (Walk)", "Auto Farm Quests Actives (Walk)")
L("tipAutoFarmQuest", "Automatically walks (even to unstreamed QuestAreas) to complete Defeat, Visit, and Boss quests.", "Aktif questlerin içeriğine göre (Defeat/Visit/Boss, gerekirse QuestAreas'a yürüyerek) otomatik tamamlar.", "Otomatis berjalan (termasuk ke QuestAreas) untuk menyelesaikan quest Defeat, Visit, dan Boss.", "Läuft automatisch (auch zu QuestAreas), um Defeat-, Visit- und Boss-Quests abzuschließen.", "Caminha automaticamente (inclusive até QuestAreas) para concluir quests de Derrotar, Visitar e Boss.", "Marche automatiquement (y compris vers QuestAreas) pour finir les quests Defeat, Visit et Boss.")
L("togQuestUseAura", "Quest Farm AoE Kill Aura [Risky]", "Quest Farm AoE Kill Aura [Risky]", "Quest Farm AoE Kill Aura [Risky]", "Quest Farm AoE Kill Aura [Risky]", "Quest Farm AoE Kill Aura [Risky]", "Quest Farm AoE Kill Aura [Risky]")
L("tipQuestUseAura", "Applies Kill Aura to nearby matching quest mobs (respects Safe/Rage mode).", "Quest farm yaparken yakındaki aynı tip moblara Kill Aura uygular (Safe/Rage moduna uyar).", "Menerapkan Kill Aura ke mob quest terdekat yang sesuai (mengikuti mode Safe/Rage).", "Wendet Kill Aura auf passende Quest-Mobs in der Nähe an (beachtet Safe/Rage).", "Aplica Kill Aura em mobs de quest próximos (respeita modo Safe/Rage).", "Applique Kill Aura aux mobs de quest proches (respecte le mode Safe/Rage).")
L("ddQuestBoard", "Quest Board", "Quest Panosu", "Papan Quest", "Quest-Brett", "Quadro de Quest", "Tableau de Quest")
L("togIncludeMiniboss", "Include Miniboss Offers", "Miniboss Görevlerini Dahil Et", "Sertakan Quest Miniboss", "Miniboss-Quests einbeziehen", "Incluir Ofertas de Miniboss", "Inclure Offres Miniboss")
L("btnTakeQuests", "Walk & Take Eligible Quests", "Yürü ve Uygun Questleri Al", "Jalan & Ambil Quest Tersedia", "Zum Brett laufen & Quests annehmen", "Andar & Pegar Quests Elegíveis", "Marcher & Prendre Quests")

L("gbRanged", "Ranged Silent Aim & Utility", "Menzilli Silent Aim & Araçlar", "Silent Aim Jarak Jauh & Utilitas", "Fernkampf Silent Aim & Extras", "Silent Aim à Distância & Utilidades", "Silent Aim à Distance & Utilitaires")
L("togSilentAim", "Bow / Magic Silent Aim [Risky]", "Yay / Büyü Silent Aim [Risky]", "Bow / Magic Silent Aim [Risky]", "Bogen / Magie Silent Aim [Risky]", "Arco / Magia Silent Aim [Risky]", "Arc / Magie Silent Aim [Risky]")
L("tipSilentAim", "Locks bow/magic projectiles onto the target inside your FOV via WeaponController.GetAim.", "WeaponController.GetAim üzerinden ok/büyü atışlarını hedefe kilitler.", "Mengunci proyektil panah/sihir ke target melalui WeaponController.GetAim.", "Lenkt Pfeile/Magie über WeaponController.GetAim direkt auf das Ziel.", "Trava projéteis de arco/magia no alvo via WeaponController.GetAim.", "Verrouille les projectiles d'arc/magie sur la cible via WeaponController.GetAim.")
L("ddSilentTargets", "Silent Aim Targets", "Silent Aim Hedefleri", "Target Silent Aim", "Silent Aim Ziele", "Alvos Silent Aim", "Cibles Silent Aim")
L("ddSilentHitPart", "Aim Part", "Nişan Bölgesi", "Bagian Target", "Zielkörperteil", "Parte do Alvo", "Partie Visée")
L("togSilentFov", "Use FOV Circle", "FOV Çemberini Göster", "Tampilkan Lingkaran FOV", "FOV-Kreis anzeigen", "Usar Círculo FOV", "Afficher Cercle FOV")
L("slSilentFovRadius", "FOV Radius", "FOV Yarıçapı", "Radius FOV", "FOV-Radius", "Raio do FOV", "Rayon du FOV")
L("slSilentMaxDist", "Max Aim Distance (m)", "Maks. Nişan Mesafesi (m)", "Jarak Bidik Maks (m)", "Max. Zieldistanz (m)", "Distância Máx de Mira (m)", "Distance Max de Visée (m)")
L("divUtility", "Utility", "Ekstralar", "Utilitas", "Extras", "Utilidades", "Utilitaires")
L("togNoCamShake", "No Camera Shake", "Kamera Sallantısını Kapat", "Matikan Getaran Kamera", "Kamera-Wackeln aus", "Sem Tremor de Câmera", "Sans Tremblement Caméra")
L("togAntiAfk", "Anti-AFK", "Anti-AFK", "Anti-AFK", "Anti-AFK", "Anti-AFK", "Anti-AFK")
L("togAntiStaff", "Anti-Staff (Auto Leave)", "Anti-Staff (Otomatik Çıkış)", "Anti-Staff (Keluar Otomatis)", "Anti-Staff (Auto-Verlassen)", "Anti-Staff (Sair Auto)", "Anti-Staff (Quitter Auto)")
L("tipAntiStaff", "Auto-enabled: warns and kicks/leaves the server immediately if an Owner, Admin, Developer, or Staff joins.", "Varsayılan açık: Sunucuda Owner, Admin, Developer veya Staff varsa veya girerse uyarı verip oyundan çıkar.", "Aktif otomatis: memberi peringatan lalu keluar dari server jika ada Owner, Admin, Developer, atau Staff.", "Standardmäßig an: warnt und verlässt den Server sofort, wenn ein Owner, Admin, Developer oder Staff beitritt.", "Ativo por padrão: avisa e sai do servidor na hora se um Owner, Admin, Developer ou Staff entrar.", "Activé par défaut : avertit et quitte immédiatement si un Owner, Admin, Developer ou Staff rejoint.")
L("togCrosshair", "Custom Crosshair", "Özel Nişangah", "Crosshair Kustom", "Eigenes Fadenkreuz", "Mira Personalizada", "Réticule Personnalisé")
L("slCrosshairSize", "Crosshair Size", "Nişangah Boyutu", "Ukuran Crosshair", "Fadenkreuz-Größe", "Tamanho da Mira", "Taille du Réticule")

-- Movement
L("gbMove", "Speed & Jump", "Hız & Zıplama", "Kecepatan & Lompat", "Tempo & Sprung", "Velocidade & Pulo", "Vitesse & Saut")
L("togInfSprint", "Infinite Sprint (FreeSprint)", "Sınırsız Koşu (FreeSprint)", "Sprint Tak Terbatas (FreeSprint)", "Unendlich Sprinten (FreeSprint)", "Sprint Infinito (FreeSprint)", "Sprint Infini (FreeSprint)")
L("tipInfSprint", "Removes stamina drain while sprinting.", "Sprint sırasında stamina kesilmesini kaldırır.", "Menghapus pengurangan stamina saat berlari.", "Verhindert Ausdauerverlust beim Sprinten.", "Remove o gasto de estamina ao correr.", "Supprime la perte d'endurance en sprintant.")
L("togWalkSpeed", "Enable WalkSpeed Bonus [Risky]", "WalkSpeed Bonusu Aç [Risky]", "Aktifkan Bonus WalkSpeed [Risky]", "WalkSpeed-Bonus aktivieren [Risky]", "Ativar Bônus WalkSpeed [Risky]", "Activer Bonus WalkSpeed [Risky]")
L("slWalkSpeed", "WalkSpeed Bonus (+)", "WalkSpeed Bonusu (+)", "Bonus WalkSpeed (+)", "WalkSpeed-Bonus (+)", "Bônus WalkSpeed (+)", "Bonus WalkSpeed (+)")
L("togJumpPower", "Custom JumpPower [Risky]", "Özel JumpPower [Risky]", "JumpPower Kustom [Risky]", "Eigene JumpPower [Risky]", "JumpPower Personalizado [Risky]", "JumpPower Personnalisé [Risky]")
L("slJumpPower", "JumpPower", "JumpPower", "JumpPower", "JumpPower", "JumpPower", "JumpPower")
L("togInfJump", "Infinite Jump [Risky]", "Infinite Jump [Risky]", "Infinite Jump [Risky]", "Infinite Jump [Risky]", "Infinite Jump [Risky]", "Infinite Jump [Risky]")
L("tipInfJump", "Lets you jump infinitely in mid-air (increases 'In the air' % in server replay = Risky).", "Havada sınırsız zıplamanızı sağlar (Replay kaydında havada kalma oranını yükselttiği için Risky).", "Memungkinkan lompat di udara tanpa batas (meningkatkan % di udara di replay = Risky).", "Ermöglicht unendliches Springen in der Luft (erhöht Luft-Anteil im Replay = Risky).", "Permite pular infinitamente no ar (aumenta % no ar no replay = Risky).", "Permet de sauter à l'infini en l'air (augmente le % en l'air dans le replay = Risky).")
L("gbDash", "Dash / Dodge & Mobility", "Dash / Dodge & Hareketlilik", "Dash / Dodge & Mobilitas", "Dash / Dodge & Mobilität", "Dash / Dodge & Mobilidade", "Dash / Dodge & Mobilité")
L("togReduceDash", "Reduce Dash / Dodge Cooldown [Risky]", "Dash / Dodge Cooldown Azalt [Risky]", "Kurangi Cooldown Dash / Dodge [Risky]", "Dash / Dodge Cooldown reduzieren [Risky]", "Reduzir Cooldown Dash / Dodge [Risky]", "Réduire Cooldown Dash / Dodge [Risky]")
L("tipReduceDash", "Reduces dash cooldown down to the minimum allowed multiplier (0.4x).", "Dash bekleme süresini oyunun izin verdiği en alt sınıra (0.4x) düşürür.", "Mengurangi cooldown dash hingga batas terendah yang diizinkan (0.4x).", "Verringert den Dash-Cooldown auf das erlaubte Minimum (0.4x).", "Reduz o cooldown do dash até o limite mínimo permitido (0.4x).", "Réduit le cooldown du dash au minimum autorisé (0.4x).")
L("slDashCd", "Cooldown Reduction (%)", "Cooldown Azaltma (%)", "Pengurangan Cooldown (%)", "Cooldown-Reduzierung (%)", "Redução de Cooldown (%)", "Réduction Cooldown (%)")
L("slDashSpeed", "Dash Speed Bonus (%)", "Dash Hız Bonusu (%)", "Bonus Kecepatan Dash (%)", "Dash-Tempo-Bonus (%)", "Bônus Velocidade Dash (%)", "Bonus Vitesse Dash (%)")
L("divCombatMob", "Combat Mobility", "Savaş Hareketliliği", "Mobilitas Pertarungan", "Kampf-Mobilität", "Mobilidade em Combate", "Mobilité en Combat")
L("togNoSlowdown", "No Slowdown (Bow / Hit / Skill) [Risky]", "No Slowdown (Yay / Hit / Skill) [Risky]", "No Slowdown (Bow / Hit / Skill) [Risky]", "No Slowdown (Bogen / Hit / Skill) [Risky]", "No Slowdown (Arco / Hit / Skill) [Risky]", "No Slowdown (Arc / Hit / Skill) [Risky]")
L("tipNoSlowdown", "Removes movement slowdown when drawing bows, getting hit, or casting skills.", "Ok sıkarken (BowSlow), hasar alınca (HitSlow) ve skill kullanırken yavaşlamayı kaldırır.", "Menghapus perlambatan gerak saat menarik panah, terkena hit, atau memakai skill.", "Entfernt Verlangsamung beim Spannen von Bögen, Treffern oder Skill-Casts.", "Remove a lentidão ao puxar arco, sofrer hit ou usar skills.", "Supprime le ralentissement à l'arc, aux coups reçus ou aux skills.")

-- World & Teleports
L("gbTeleports", "Quick Teleports", "Hızlı Işınlanma", "Teleport Cepat", "Schnell-Teleports", "Teleporte Rápido", "Téléportation Rapide")
L("ddTpBeacon", "Select Beacon", "Beacon Seç", "Pilih Beacon", "Beacon wählen", "Selecionar Beacon", "Choisir un Beacon")
L("btnTpBeacon", "Teleport to Beacon [Risky]", "Beacon'a Işınlan [Risky]", "Teleport ke Beacon [Risky]", "Zum Beacon teleportieren [Risky]", "Teleportar para Beacon [Risky]", "Téléporter au Beacon [Risky]")
L("ddTpBoss", "Select Boss Spawn", "Boss Alanı Seç", "Pilih Lokasi Boss", "Boss-Spawn wählen", "Selecionar Spawn de Boss", "Choisir Spawn de Boss")
L("btnTpBoss", "Teleport to Boss Area [Risky]", "Boss Alanına Işınlan [Risky]", "Teleport ke Area Boss [Risky]", "Zum Boss-Bereich teleportieren [Risky]", "Teleportar para Área do Boss [Risky]", "Téléporter à la Zone Boss [Risky]")
L("btnTpChest", "Teleport to Nearest Own Chest [Risky]", "En Yakın Kendi Sandığına Işınlan [Risky]", "Teleport ke Peti Sendiri Terdekat [Risky]", "Zur nächsten eigenen Truhe [Risky]", "Teleportar para Meu Baú Próximo [Risky]", "Téléporter à Mon Coffre Proche [Risky]")
L("gbBeacon", "Beacon Attune", "Beacon Aktifleştirme", "Aktivasi Beacon", "Beacon aktivieren", "Ativar Beacon", "Activer les Beacons")
L("ddAttuneBeacon", "Select Beacon to Attune", "Aktifleştirilecek Beacon", "Pilih Beacon untuk Diaktifkan", "Beacon zum Aktivieren", "Selecionar Beacon para Ativar", "Choisir Beacon à Activer")
L("togTpBeforeAttune", "Auto Teleport Before Attune [Risky]", "Aktifleştirmeden Önce Işınlan [Risky]", "Auto Teleport Sebelum Aktivasi [Risky]", "Auto-Teleport vor Aktivierung [Risky]", "Auto Teleportar Antes de Ativar [Risky]", "Auto Téléport Avant Activation [Risky]")
L("tipTpBeforeAttune", "Teleports near the Beacon to pass the 20-stud server range check, then returns (Risky).", "Sunucunun 20 stud mesafe kontrolünü geçmek için Beacon yanına ışınlanıp sonra geri döner (Teleport Risky).", "Teleport ke dekat Beacon untuk melewati cek jarak 20 stud lalu kembali (Risky).", "Teleportiert zum Beacon, um die 20-Stud-Prüfung zu erfüllen, und kehrt zurück (Risky).", "Teleporta perto do Beacon para passar no limite de 20 studs e retorna (Risky).", "Téléporte près du Beacon pour valider les 20 studs puis revient (Risky).")
L("btnAttuneOne", "Attune Selected Beacon", "Seçili Beacon'ı Aktifleştir", "Aktifkan Beacon Terpilih", "Gewählten Beacon aktivieren", "Ativar Beacon Selecionado", "Activer le Beacon Choisi")
L("btnAttuneAll", "Attune All Unattuned Beacons", "Tüm Açılmamış Beacon'ları Aç", "Aktifkan Semua Beacon", "Alle fehlenden Beacons aktivieren", "Ativar Todos os Beacons", "Activer Tous les Beacons")
L("gbMerch", "Quick Sell & Quick Bank", "Hızlı Satış & Quick Bank", "Jual Cepat & Quick Bank", "Schnellverkauf & Quick Bank", "Venda Rápida & Quick Bank", "Vente Rapide & Quick Bank")
L("ddSellRarity", "Rarity Filter (Sell)", "Nadirlik Filtresi (Satış)", "Filter Rarity (Jual)", "Seltenheitsfilter (Verkauf)", "Filtro de Raridade (Venda)", "Filtre Rareté (Vente)")
L("tipSellRarity", "Choose item rarities to sell (favorited, locked, upgraded, and equipped items are skipped).", "Satılacak item nadirliklerini seçin (Favori/Kilitli/Takılı itemler atlanır).", "Pilih rarity item untuk dijual (item favorit/terkunci/terpasang dilewati).", "Wähle zu verkaufende Seltenheiten (favorisierte/gesperrte/ausgerüstete Items bleiben sicher).", "Escolha raridades para vender (itens favoritos/bloqueados/equipados são ignorados).", "Choisissez les raretés à vendre (favoris/verrouillés/équipés ignorés).")
L("ddSellCat", "Category Filter", "Kategori Filtresi", "Filter Kategori", "Kategoriefilter", "Filtro de Categoria", "Filtre Catégorie")
L("btnQuickSell", "Quick Sell Selected Rarities", "Seçili Nadirlikleri Hızlı Sat", "Jual Cepat Rarity Terpilih", "Ausgewählte Seltenheiten verkaufen", "Vender Raridades Selecionadas", "Vendre les Raretés Choisies")
L("togAutoSell", "Auto Sell Matching Rarities", "Eşleşen Nadirlikleri Oto Sat", "Jual Otomatis Rarity Cocok", "Passende Seltenheiten Auto-Verkauf", "Venda Auto de Raridades", "Vente Auto des Raretés")
L("tipAutoSell", "Automatically sells matching items at the configured interval.", "Seçilen raritylerdeki eşyaları otomatik satar.", "Menjual item yang cocok secara otomatis sesuai interval.", "Verkauft passende Gegenstände automatisch im gewählten Intervall.", "Vende itens correspondentes automaticamente no intervalo.", "Vend automatiquement les objets correspondants selon l'intervalle.")
L("slAutoSellInt", "Auto Sell Interval (s)", "Oto Satış Aralığı (sn)", "Interval Jual Otomatis (dtk)", "Auto-Verkauf-Intervall (s)", "Intervalo Venda Auto (s)", "Intervalle Vente Auto (s)")
L("divBank", "Quick Bank", "Quick Bank", "Quick Bank", "Quick Bank", "Quick Bank", "Quick Bank")
L("statBankCap", "Bank Capacity", "Bank Kapasitesi", "Kapasitas Bank", "Bank-Kapazität", "Capacidade do Bank", "Capacité de la Bank")
L("btnRefreshBank", "Refresh Bank Info", "Bank Bilgisini Yenile", "Segarkan Info Bank", "Bank-Info aktualisieren", "Atualizar Info do Bank", "Actualiser Infos Bank")
L("btnDepositMats", "Quick Deposit Materials", "Materyalleri Bank'a Yatır", "Simpan Material ke Bank", "Materialien schnell einlagern", "Depositar Materiais Rápido", "Déposer Matériaux Rapide")
L("gbLoot", "Chests & Loot Automation", "Sandık & Ganimet Otomasyonu", "Otomatisasi Peti & Loot", "Truhen- & Loot-Automatisierung", "Automação de Baús e Loot", "Coffres & Butin Auto")
L("togAutoOpenChests", "Auto Open Own Chests (Walk)", "Kendi Sandıklarını Oto Aç (Walk)", "Buka Peti Sendiri Otomatis (Walk)", "Eigene Truhen Auto-Öffnen (Walk)", "Abrir Próprios Baús Auto (Walk)", "Ouvrir Mes Coffres Auto (Walk)")
L("tipAutoOpenChests", "Walks to your Quest Chests (even in combat) and opens them when no selected enemy is nearby.", "Yakında seçili düşman yoksa (combat bitmesini beklemeden) yürüyüp kendi sandıklarını açar.", "Berjalan ke Quest Chest milikmu (walau dalam combat) saat tidak ada musuh terpilih di dekatmu.", "Läuft zu deinen Quest-Truhen (auch im Kampf), wenn kein gewählter Gegner in der Nähe ist.", "Caminha até seus Baús de Quest (mesmo em combate) quando não há inimigo selecionado perto.", "Marche vers vos coffres (même en combat) s'il n'y a aucun ennemi ciblé proche.")
L("togAutoCollectDrops", "Auto Collect Own Loot (Walk)", "Kendi Lootunu Oto Topla (Walk)", "Ambil Loot Sendiri Otomatis (Walk)", "Eigenen Loot Auto-Sammeln (Walk)", "Coletar Próprio Loot Auto (Walk)", "Ramasser Mon Butin Auto (Walk)")
L("tipAutoCollectDrops", "Walks to your dropped items / skills on the ground when no selected enemy is nearby.", "Yakında seçili düşman yoksa yere düşen kendi item/skill lootlarını yürüyerek toplar.", "Berjalan mengambil item/skill milikmu di tanah saat tidak ada musuh terpilih di dekatmu.", "Sammelt deine gedroppten Items/Skills am Boden ein, wenn kein gewählter Gegner nah ist.", "Caminha para coletar seus itens/skills no chão quando não há inimigo selecionado perto.", "Marche ramasser vos objets/skills au sol s'il n'y a aucun ennemi ciblé proche.")
L("slLootMaxDist", "Max Chest / Loot Distance (studs)", "Maks. Sandık / Loot Mesafesi (studs)", "Jarak Maks Peti / Loot (studs)", "Max. Truhen-/Loot-Distanz (Studs)", "Distância Máx Baú / Loot (studs)", "Distance Max Coffre / Butin (studs)")
L("slLootSafeDist", "Pause Loot If Target Within (studs)", "Düşman Varsa Beklet Mesafesi (studs)", "Jeda Loot Jika Ada Musuh (studs)", "Loot pausieren bei Ziel in (Studs)", "Pausar Loot se Inimigo em (studs)", "Pause Butin si Cible à (studs)")
L("tipLootSafeDist", "Pauses walking to chests/loot if a selected farm/quest enemy is within this radius (default 35).", "Bu mesafe içinde seçili saldırılacak düşman varsa önce onu keser, yoksa chest/loota gider.", "Menjeda menuju peti/loot jika ada musuh target farm/quest di dalam radius ini (default 35).", "Pausiert Truhen/Loot, wenn ein gewähltes Ziel innerhalb dieses Radius ist (Standard 35).", "Pausa a coleta se um inimigo selecionado estiver dentro deste raio (padrão 35).", "Met en pause le butin si un ennemi ciblé se trouve dans ce rayon (défaut 35).")
L("disChestRf", "QuestChest_RF not found.", "QuestChest_RF bulunamadı.", "QuestChest_RF tidak ditemukan.", "QuestChest_RF nicht gefunden.", "QuestChest_RF não encontrado.", "QuestChest_RF introuvable.")

-- Visuals
L("gbPreview", "Live 3D Preview", "Canlı 3D Önizleme", "Pratinjau 3D Langsung", "Live-3D-Vorschau", "Prévia 3D ao Vivo", "Aperçu 3D en Direct")
L("togPrevSpin", "Auto-Rotate 3D Model", "3D Modeli Otomatik Döndür", "Putar Model 3D Otomatis", "3D-Modell automatisch drehen", "Girar Modelo 3D Auto", "Rotation Auto Modèle 3D")
L("btnPrevRefresh", "Refresh Character Clone", "Karakter Klonunu Yenile", "Segarkan Klon Karakter", "Charakter-Klon neu laden", "Recarregar Clone do Personagem", "Recharger Clone du Personnage")
L("gbPlayerEsp", "Player ESP", "Oyuncu ESP", "ESP Pemain", "Spieler-ESP", "ESP de Jogadores", "ESP Joueurs")
L("togPlayerEsp", "Enable Player ESP", "Oyuncu ESP'sini Aç", "Aktifkan Player ESP", "Spieler-ESP aktivieren", "Ativar ESP de Jogadores", "Activer ESP Joueurs")
L("segBoxStyle", "Box Style", "Box Stili", "Gaya Box", "Box-Stil", "Estilo da Box", "Style de Box")
L("togBoxFill", "Box Fill Shading", "Box İç Dolgu", "Isian Warna Box", "Box-Füllung", "Preenchimento da Box", "Remplissage Box")
L("slBoxAlpha", "Box Fill Transparency", "Box Dolgu Şeffaflığı", "Transparansi Isian Box", "Box-Füll-Transparenz", "Transparência da Box", "Transparence Box")
L("togPlayerGlow", "Player Glow / Chams", "Oyuncu Glow / Chams", "Glow / Chams Pemain", "Spieler Glow / Chams", "Glow / Chams Jogador", "Glow / Chams Joueur")
L("ddGlowStyle", "Glow / Chams Material", "Glow / Chams Materyali", "Material Glow / Chams", "Glow / Chams Material", "Material Glow / Chams", "Matériau Glow / Chams")
L("slGlowAlpha", "Glow Transparency", "Glow Şeffaflığı", "Transparansi Glow", "Glow-Transparenz", "Transparência Glow", "Transparence Glow")
L("divElements", "Elements", "Öğeler", "Elemen", "Elemente", "Elementos", "Éléments")
L("espName", "Name", "İsim", "Nama", "Name", "Nome", "Nom")
L("espHp", "Health Bar", "Can Barı", "Bar Darah", "Lebensleiste", "Barra de Vida", "Barre de Vie")
L("espHpText", "Health Number", "Can Sayısı", "Angka Darah", "Lebenswert", "Valor da Vida", "Points de Vie")
L("espDist", "Distance (m)", "Mesafe (m)", "Jarak (m)", "Distanz (m)", "Distância (m)", "Distance (m)")
L("espTool", "Held Weapon", "Eldeki Silah", "Senjata Dipegang", "Gehaltene Waffe", "Arma Equipada", "Arme Tenue")
L("espSkel", "Skeleton ESP", "Skeleton ESP", "Skeleton ESP", "Skeleton ESP", "Skeleton ESP", "Skeleton ESP")
L("espHeadDot", "Head Dot", "Head Dot", "Head Dot", "Head Dot", "Head Dot", "Head Dot")
L("espTracer", "Tracers", "Tracers", "Tracers", "Tracers", "Tracers", "Tracers")
L("segTracerOrigin", "Tracer Origin", "Tracer Başlangıcı", "Asal Tracer", "Tracer-Ursprung", "Origem do Tracer", "Origine du Tracer")
L("slMaxDist", "Max Distance (m)", "Maks. Mesafe (m)", "Jarak Maks (m)", "Max. Distanz (m)", "Distância Máx (m)", "Distance Max (m)")

L("gbMobEsp", "Mob & Boss ESP", "Mob & Boss ESP", "ESP Mob & Boss", "Mob & Boss ESP", "ESP de Mob & Boss", "ESP Mob & Boss")
L("togMobEsp", "Enable Mob & Boss ESP", "Mob & Boss ESP'yi Aç", "Aktifkan Mob & Boss ESP", "Mob & Boss ESP aktivieren", "Ativar ESP Mob & Boss", "Activer ESP Mob & Boss")
L("ddMobFilter", "Included Mobs & Bosses", "Dahil Edilen Mob & Bosslar", "Mob & Boss Termasuk", "Enthaltene Mobs & Bosse", "Mobs & Bosses Incluídos", "Mobs & Boss Inclus")
L("tipMobFilter", "Select which mobs and bosses appear in ESP.", "ESP'de hangi mobların ve bossların görüneceğini seçin.", "Pilih mob dan boss mana yang tampil di ESP.", "Wähle aus, welche Mobs und Bosse im ESP erscheinen.", "Escolha quais mobs e bosses aparecem no ESP.", "Choisissez quels mobs et boss afficher dans l'ESP.")
L("togBossGold", "Gold Boss Color Override", "Bosslar İçin Altın Renk", "Warna Emas Khusus Boss", "Gold-Farbe für Bosse", "Cor Dourada para Boss", "Couleur Or pour Boss")
L("togMobGlow", "Mob Glow / Chams", "Mob Glow / Chams", "Glow / Chams Mob", "Mob Glow / Chams", "Glow / Chams Mob", "Glow / Chams Mob")

L("gbWorldEsp", "World & Loot ESP", "Dünya & Ganimet ESP", "ESP Dunia & Loot", "Welt & Loot ESP", "ESP de Mundo & Loot", "ESP Monde & Loot")
L("togChestEsp", "Quest Chests ESP (Own Only)", "Quest Chest ESP (Sadece Senin)", "Quest Chest ESP (Milik Sendiri)", "Quest Chest ESP (Nur Eigene)", "Quest Chest ESP (Só Meus)", "Quest Chest ESP (Les Miens)")
L("togDropEsp", "Item Drops ESP", "Item Drop ESP", "ESP Item Drop", "Item-Drop ESP", "ESP de Drops", "ESP Objets au Sol")
L("togBeaconEsp", "Beacons ESP", "Beacon ESP", "ESP Beacon", "Beacon ESP", "ESP de Beacons", "ESP Beacons")
L("togBossSpawnEsp", "Boss Spawns ESP", "Boss Spawn ESP", "ESP Spawn Boss", "Boss-Spawn ESP", "ESP Spawns de Boss", "ESP Spawns de Boss")
L("slWorldMaxDist", "World ESP Max Dist (m)", "Dünya ESP Maks. Mesafe (m)", "Jarak Maks ESP Dunia (m)", "Welt-ESP Max. Distanz (m)", "Distância Máx ESP Mundo (m)", "Portée Max ESP Monde (m)")

L("gbLight", "Environment & Lighting", "Ortam & Aydınlatma", "Lingkungan & Pencahayaan", "Umgebung & Beleuchtung", "Ambiente & Iluminação", "Environnement & Éclairage")
L("togNoFog", "No Fog / Clear Atmosphere", "No Fog / Sisi Kaldır", "No Fog / Hapus Kabut", "No Fog / Nebel entfernen", "No Fog / Limpar Neblina", "No Fog / Sans Brouillard")
L("togFullbright", "Fullbright", "Fullbright", "Fullbright", "Fullbright", "Fullbright", "Fullbright")
L("togRemoveGrass", "Remove Grass (Terrain + GrassWake)", "Çimleri Kaldır (Terrain + GrassWake)", "Hapus Rumput (Terrain + GrassWake)", "Gras entfernen (Terrain + GrassWake)", "Remover Grama (Terrain + GrassWake)", "Supprimer l'Herbe (Terrain + GrassWake)")
L("togTimeChanger", "Time Changer", "Saat Değiştirici", "Pengubah Waktu", "Zeit-Änderung", "Alterar Horário", "Changer l'Heure")
L("slClockTime", "Clock Time", "Oyun Saati", "Waktu Jam", "Uhrzeit", "Horário", "Heure")

L("gbQol", "Performance QoL & Boss HUD", "Performans & Boss HUD", "Performa QoL & Boss HUD", "Leistungs-QoL & Boss HUD", "Desempenho QoL & Boss HUD", "Perf QoL & Boss HUD")
L("togHideAuras", "Hide Other Players' Auras", "Diğer Oyuncu Auralarını Gizle", "Sembunyikan Aura Pemain Lain", "Auren anderer Spieler ausblenden", "Ocultar Auras de Outros", "Masquer Auras des Joueurs")
L("togHideShadows", "Hide Other Players' Shadows", "Diğer Oyuncu Gölgelerini Gizle", "Sembunyikan Bayangan Pemain Lain", "Schatten anderer Spieler ausblenden", "Ocultar Sombras de Outros", "Masquer Ombres des Joueurs")
L("togHidePets", "Hide Other Players' Pets", "Diğer Oyuncu Petlerini Gizle", "Sembunyikan Pet Pemain Lain", "Haustiere anderer Spieler ausblenden", "Ocultar Pets de Outros", "Masquer Familiers des Joueurs")
L("togItemMagnet", "Game Built-In Item Magnet", "Oyunun Yerleşik Item Magnet'i", "Item Magnet Bawaan Game", "Eingebauter Item Magnet", "Item Magnet Nativo do Jogo", "Item Magnet Natif du Jeu")
L("divAnimFx", "Animations & Combat FX", "Animasyon & Savaş Efektleri", "Animasi & Efek Pertarungan", "Animationen & Kampf-FX", "Animações & Efeitos de Combate", "Animations & Effets de Combat")
L("togDisableAnim", "Disable Attack Animations", "Saldırı Animasyonlarını Gizle", "Nonaktifkan Animasi Serangan", "Angriffsanimationen aus", "Desativar Animações de Ataque", "Désactiver Animations d'Attaque")
L("tipDisableAnim", "Hides attack animations (Weight -> 0) without affecting damage or combos.", "Hasarı/komboyu bozmadan saldırı animasyonlarını gizler (Weight -> 0).", "Menyembunyikan animasi serangan (Weight -> 0) tanpa memengaruhi damage atau kombo.", "Versteckt Angriffsanimationen (Weight -> 0) ohne Einfluss auf Schaden oder Kombos.", "Oculta animações de ataque (Weight -> 0) sem afetar dano ou combos.", "Masque les animations d'attaque (Weight -> 0) sans affecter dégâts ou combos.")
L("togDisableVfx", "Disable Attack & Hit Particles", "Saldırı & Vuruş Partiküllerini Gizle", "Nonaktifkan Partikel Serangan & Hit", "Angriffs- & Trefferpartikel aus", "Desativar Partículas de Ataque", "Désactiver Particules d'Attaque")
L("tipDisableVfx", "Hides sword trails, hit sparks, and ClientVFX particles to boost FPS.", "Kılıç izi, vuruş kıvılcımı ve ClientVFX/Temp partiküllerini gizler (FPS artırır).", "Menyembunyikan jejak pedang, percikan hit, dan partikel ClientVFX untuk menaikkan FPS.", "Versteckt Schwertspuren, Funken und ClientVFX-Partikel für mehr FPS.", "Oculta rastros, faíscas e partículas ClientVFX para aumentar o FPS.", "Masque les traînées, étincelles et particules ClientVFX pour gagner des FPS.")
L("togHideDmg", "Hide Damage Numbers", "Hasar Sayılarını Gizle", "Sembunyikan Angka Damage", "Schadenszahlen ausblenden", "Ocultar Números de Dano", "Masquer Chiffres de Dégâts")
L("togHideHitFx", "Hide Hit Impact Effects", "Vuruş Efektlerini Gizle", "Sembunyikan Efek Dampak Hit", "Treffereffekte ausblenden", "Ocultar Efeitos de Impacto", "Masquer Effets d'Impact")
L("ddVfxFilter", "Game VFX Filter", "Oyun VFX Filtresi", "Filter VFX Game", "Spiel-VFX-Filter", "Filtro VFX do Jogo", "Filtre VFX du Jeu")
L("divBossTimers", "Boss Timers", "Boss Sayaçları", "Timer Boss", "Boss-Timer", "Temporizadores Boss", "Chronos Boss")
L("togBossHud", "Boss Timer On-Screen HUD", "Ekranda Canlı Boss Timer HUD", "HUD Timer Boss di Layar", "Boss-Timer Bildschirm-HUD", "HUD de Timer de Boss na Tela", "HUD Chrono Boss à l'Écran")
L("tipBossHud", "Displays live ALIVE status and respawn countdowns for all bosses on screen.", "Tüm bossların ALIVE / geri sayım süresini ekranda canlı gösterir.", "Menampilkan status ALIVE & hitung mundur respawn semua boss secara langsung.", "Zeigt Live-ALIVE-Status und Respawn-Countdowns aller Bosse auf dem Bildschirm.", "Exibe status ALIVE e contagem regressiva dos bosses ao vivo na tela.", "Affiche en direct le statut ALIVE et le compte à rebours des boss à l'écran.")
L("slBossHudY", "Boss HUD Vertical Offset", "Boss HUD Dikey Konumu", "Posisi Vertikal Boss HUD", "Boss-HUD Vertikaler Versatz", "Posição Vertical Boss HUD", "Position Verticale Boss HUD")

-- Settings
L("gbMenu", "Menu Controls", "Menü Kontrolleri", "Kontrol Menu", "Menü-Steuerung", "Controles do Menu", "Contrôles du Menu")
L("lblMenuKey", "Menu Toggle Key", "Menü Aç/Kapat Tuşu", "Tombol Buka/Tutup Menu", "Menü-Taste", "Tecla do Menu", "Touche du Menu")
L("ddNotifySide", "Notification Side", "Bildirim Yönü", "Sisi Notifikasi", "Benachrichtigungsseite", "Lado das Notificações", "Côté des Notifications")
L("btnUnload", "Unload & Restore All", "Kapat ve Her Şeyi Sıfırla", "Tutup & Pulihkan Semua", "Entladen & Alles zurücksetzen", "Descarregar e Restaurar Tudo", "Décharger et Tout Restaurer")
L("gbHud", "HUD Overlays", "HUD Katmanları", "Overlay HUD", "HUD-Overlays", "Camadas HUD", "Superpositions HUD")
L("togWatermark", "Watermark HUD", "Watermark HUD", "Watermark HUD", "Watermark HUD", "Watermark HUD", "Watermark HUD")
L("togKeybinds", "Active Keybinds HUD", "Aktif Keybinds HUD", "HUD Keybinds Aktif", "Aktive Keybinds HUD", "HUD Keybinds Ativos", "HUD Keybinds Actifs")
L("togMobilePill", "Floating Toggle Pill", "Yüzen Aç/Kapat Butonu", "Tombol Mengambang", "Schwebender Menü-Button", "Botão Flutuante", "Bouton Flottant")
L("togQuickDock", "Mini Quick Dock (Bottom Bar)", "Alt Hızlı Erişim Çubuğu", "Dock Cepat Mini (Bawah)", "Mini Quick Dock (Unten)", "Mini Quick Dock (Inferior)", "Mini Quick Dock (Bas)")
L("togCompactRail", "Compact Sidebar Rail", "Daraltılmış Yan Menü", "Bilah Samping Ringkas", "Kompakte Seitenleiste", "Barra Lateral Compacta", "Barre Latérale Compacte")

-- Disabled tooltips
L("disHitbox", "HitboxController / WeaponController not found.", "HitboxController / WeaponController bulunamadı.", "HitboxController / WeaponController tidak ditemukan.", "HitboxController / WeaponController nicht gefunden.", "HitboxController / WeaponController não encontrado.", "HitboxController / WeaponController introuvable.")
L("disAutoM1", "Settings / WeaponController not found.", "Settings / WeaponController bulunamadı.", "Settings / WeaponController tidak ditemukan.", "Settings / WeaponController nicht gefunden.", "Settings / WeaponController não encontrado.", "Settings / WeaponController introuvable.")
L("disSkills", "Skills controller not found.", "Skills kontrolcüsü bulunamadı.", "Kontroler Skills tidak ditemukan.", "Skills-Controller nicht gefunden.", "Controlador de Skills não encontrado.", "Contrôleur Skills introuvable.")
L("disQuests", "Quests module or Quests_RF missing.", "Quests modülü veya Quests_RF bulunamadı.", "Modul Quests atau Quests_RF tidak ditemukan.", "Quests-Modul oder Quests_RF fehlt.", "Módulo Quests ou Quests_RF ausente.", "Module Quests ou Quests_RF manquant.")
L("disQuestsMod", "Quests module not found.", "Quests modülü bulunamadı.", "Modul Quests tidak ditemukan.", "Quests-Modul nicht gefunden.", "Módulo Quests não encontrado.", "Module Quests introuvable.")
L("disWeapon", "WeaponController not found.", "WeaponController bulunamadı.", "WeaponController tidak ditemukan.", "WeaponController nicht gefunden.", "WeaponController não encontrado.", "WeaponController introuvable.")
L("disSell", "Sell_RF not found.", "Sell_RF bulunamadı.", "Sell_RF tidak ditemukan.", "Sell_RF nicht gefunden.", "Sell_RF não encontrado.", "Sell_RF introuvable.")

-- Notifications
L("notLoaded", "Loaded! Walk Auto Farm, Native Auto M1 & ESP active.", "Yüklendi! Walk Auto Farm, Yerleşik Auto M1 & ESP aktif.", "Dimuat! Walk Auto Farm, Auto M1 Bawaan & ESP aktif.", "Geladen! Walk Auto Farm, Natives Auto M1 & ESP aktiv.", "Carregado! Walk Auto Farm, Auto M1 Nativo & ESP ativos.", "Chargé ! Walk Auto Farm, Auto M1 Natif & ESP actifs.")
L("notTpTitle", "Teleport", "Işınlanma", "Teleport", "Teleport", "Teleporte", "Téléport")
L("notTpBeaconOk", "Teleported to %s.", "%s konumuna ışınlanıldı.", "Berhasil teleport ke %s.", "Zu %s teleportiert.", "Teleportado para %s.", "Téléporté vers %s.")
L("notTpBeaconFail", "Beacon position not found.", "Beacon konumu bulunamadı.", "Lokasi Beacon tidak ditemukan.", "Beacon-Position nicht gefunden.", "Posição do Beacon não encontrada.", "Position du Beacon introuvable.")
L("notTpBossOk", "Teleported to %s area.", "%s alanına ışınlanıldı.", "Berhasil teleport ke area %s.", "Zum Bereich %s teleportiert.", "Teleportado para a área %s.", "Téléporté vers la zone %s.")
L("notTpBossMobOk", "Teleported near %s.", "%s yanına ışınlanıldı.", "Berhasil teleport ke dekat %s.", "In die Nähe von %s teleportiert.", "Teleportado para perto de %s.", "Téléporté près de %s.")
L("notTpBossFail", "Boss spawn or live boss not found.", "Boss konumu veya canlı boss bulunamadı.", "Lokasi atau boss aktif tidak ditemukan.", "Boss-Spawn oder lebender Boss nicht gefunden.", "Spawn ou boss vivo não encontrado.", "Spawn ou boss vivant introuvable.")
L("notTpChestOk", "Teleported to your chest (%dm).", "Sandığına ışınlanıldı (%dm).", "Teleport ke petimu (%dm).", "Zu deiner Truhe teleportiert (%dm).", "Teleportado para o seu baú (%dm).", "Téléporté à votre coffre (%dm).")
L("notTpChestFail", "No active Quest Chest belonging to you found.", "Sana ait aktif Quest Chest bulunamadı.", "Tidak ada Quest Chest aktif milikmu.", "Keine eigene aktive Quest Chest gefunden.", "Nenhum Quest Chest ativo seu encontrado.", "Aucun Quest Chest actif vous appartenant trouvé.")
L("notPrevTitle", "3D Preview", "3D Önizleme", "Pratinjau 3D", "3D-Vorschau", "Prévia 3D", "Aperçu 3D")
L("notPrevDesc", "Reloaded character model.", "Karakter modeli yeniden yüklendi.", "Model karakter dimuat ulang.", "Charaktermodell neu geladen.", "Modelo do personagem recarregado.", "Modèle du personnage rechargé.")
L("notSellTitle", "Quick Sell", "Hızlı Satış", "Jual Cepat", "Schnellverkauf", "Venda Rápida", "Vente Rapide")
L("notSellSold", "Sold %d items (+%d Marks).", "%d item satıldı (+%d Marks).", "Terjual %d item (+%d Marks).", "%d Items verkauft (+%d Marks).", "%d itens vendidos (+%d Marks).", "%d objets vendus (+%d Marks).")
L("notSellNone", "No eligible items found in selected rarities.", "Seçilen raritylerde satılacak uygun item bulunamadı.", "Tidak ada item yang cocok di rarity terpilih.", "Keine passenden Items in den gewählten Seltenheiten.", "Nenhum item elegível nas raridades selecionadas.", "Aucun objet éligible dans ces raretés.")
L("notQuestTitle", "Quests", "Quests", "Quest", "Quests", "Quests", "Quests")
L("notQuestFull", "Active quest limit is full (%d/%d).", "Aktif görev limiti dolu (%d/%d).", "Batas quest aktif penuh (%d/%d).", "Aktives Quest-Limit erreicht (%d/%d).", "Limite de quests ativas cheio (%d/%d).", "Limite de quests actives atteinte (%d/%d).")
L("notQuestNoneAvail", "No eligible quests (<= Lv.%d) on %s.", "%s panosunda Lv.%d ve altı uygun görev yok.", "Tidak ada quest (<= Lv.%d) di %s.", "Keine passenden Quests (<= Lv.%d) auf %s.", "Sem quests elegíveis (<= Nv.%d) em %s.", "Aucune quest éligible (<= Nv.%d) sur %s.")
L("notQuestNoBoard", "Board %s not found on this floor.", "%s panosu bu katta bulunamadı.", "Papan %s tidak ditemukan di lantai ini.", "Brett %s auf dieser Etage nicht gefunden.", "Quadro %s não encontrado neste andar.", "Tableau %s introuvable à cet étage.")
L("notQuestTakenTitle", "Quest Taken", "Quest Alındı", "Quest Diambil", "Quest angenommen", "Quest Aceita", "Quest Acceptée")
L("notQuestNoneTaken", "Could not take new quests from %s.", "%s panosundan yeni görev alınamadı.", "Gagal mengambil quest baru dari %s.", "Konnte keine neuen Quests von %s annehmen.", "Não foi possível pegar novas quests de %s.", "Impossible de prendre des quests depuis %s.")
L("notBeaconTitle", "Beacon", "Beacon", "Beacon", "Beacon", "Beacon", "Beacon")
L("notBeaconStop", "%s is a Stop node, not attunable.", "%s açılabilir bir Beacon değil (Stop noktası).", "%s adalah titik Stop, tidak dapat diaktifkan.", "%s ist ein Stop-Punkt und nicht aktivierbar.", "%s é um ponto Stop, não ativável.", "%s est un point Stop, non activable.")
L("notBeaconAlready", "%s is already attuned.", "%s zaten açık (Attuned).", "%s sudah aktif (Attuned).", "%s ist bereits aktiviert.", "%s já está ativado.", "%s est déjà activé.")
L("notBeaconMissing", "%s not found in map/catalog (walk closer first).", "%s haritada/katalogda bulunamadı (önce yakınına gidin).", "%s tidak ditemukan di peta (dekati dulu).", "%s nicht auf der Karte gefunden (näher herangehen).", "%s não encontrado no mapa (aproxime-se primeiro).", "%s introuvable sur la carte (approchez-vous d'abord).")
L("notBeaconOkTitle", "Beacon Attuned", "Beacon Aktifleştirildi", "Beacon Diaktifkan", "Beacon aktiviert", "Beacon Ativado", "Beacon Activé")
L("notBeaconOkDesc", "%s activated!", "%s aktifleştirildi!", "%s diaktifkan!", "%s aktiviert!", "%s ativado!", "%s activé !")
L("notBeaconAllDesc", "Activated %d new Beacons.", "%d yeni Beacon aktifleştirildi.", "%d Beacon baru diaktifkan.", "%d neue Beacons aktiviert.", "%d novos Beacons ativados.", "%d nouveaux Beacons activés.")
L("notBankTitle", "Bank", "Bank", "Bank", "Bank", "Bank", "Bank")
L("notBankCap", "Capacity: %d / %d", "Kapasite: %d / %d", "Kapasitas: %d / %d", "Kapazität: %d / %d", "Capacidade: %d / %d", "Capacité : %d / %d")
L("notBankNoMats", "Materials folder not found.", "Materials klasörü bulunamadı.", "Folder Materials tidak ditemukan.", "Materials-Ordner nicht gefunden.", "Pasta Materials não encontrada.", "Dossier Materials introuvable.")
L("notBankDep", "Deposited %d material stacks to Bank.", "%d materyal stack'i bankaya yatırıldı.", "%d tumpuk material disimpan ke Bank.", "%d Material-Stacks in der Bank eingelagert.", "%d pilhas de materiais depositadas no Bank.", "%d piles de matériaux déposées dans la Bank.")
L("notAntiStaffTitle", "Anti-Staff Alert!", "Anti-Staff Uyarısı!", "Peringatan Anti-Staff!", "Anti-Staff Warnung!", "Alerta Anti-Staff!", "Alerte Anti-Staff !")
L("notAntiStaffLeave", "Staff detected in server: %s (@%s) [%s]. Leaving game for safety!", "Sunucuda staff tespit edildi: %s (@%s) [%s]. Güvenlik için oyundan çıkılıyor!", "Staff terdeteksi di server: %s (@%s) [%s]. Keluar untuk keamanan!", "Staff auf dem Server erkannt: %s (@%s) [%s]. Spiel wird zur Sicherheit verlassen!", "Staff detectado no servidor: %s (@%s) [%s]. Saindo por segurança!", "Staff détecté sur le serveur : %s (@%s) [%s]. Déconnexion par sécurité !")

local function refreshAllUITexts()
    for _, b in ipairs(uiBindList) do
        local obj = b.obj
        local text = tr(b.key)
        pcall(function()
            if b.kind == "section" then
                obj.Text = "  " .. string.upper(text)
            elseif b.kind == "tab" then
                if obj.Label then obj.Label.Text = text end
            elseif b.kind == "groupbox" then
                local hdr = obj.Holder and obj.Holder:FindFirstChild("Header")
                local lbl = hdr and hdr:FindFirstChildOfClass("TextLabel")
                if lbl then lbl.Text = text end
            elseif b.kind == "toggle" then
                obj:SetText(text)
                if b.extra then
                    obj.DisabledTooltip = tr(b.extra)
                end
            elseif b.kind == "button" then
                obj:SetText(text)
            elseif b.kind == "label" then
                obj:SetText(text)
            elseif b.kind == "badge" then
                obj:SetStatus(text, "Success")
            elseif b.kind == "slider" then
                local holder = obj.Holder
                local headerRow = holder and holder:FindFirstChildOfClass("Frame")
                local titleLbl = headerRow and headerRow:FindFirstChildOfClass("TextLabel")
                if titleLbl then titleLbl.Text = text end
                obj.Text = text
            elseif b.kind == "dropdown" or b.kind == "segmented" or b.kind == "progressbar" or b.kind == "statcard" then
                local holder = obj.Holder
                local titleLbl = holder and holder:FindFirstChildOfClass("TextLabel")
                if titleLbl then titleLbl.Text = text end
            elseif b.kind == "divider" then
                local lbl = obj:FindFirstChildOfClass("TextLabel")
                if lbl then lbl.Text = "  " .. string.upper(text) .. "  " end
            end
        end)
    end
end

L("warnTitle", "Development Warning", "Geliştirme Uyarısı", "Peringatan Pengembangan", "Entwicklungshinweis", "Aviso de Desenvolvimento", "Avertissement de Développement")
L("warnSub", "Please read carefully before continuing", "Devam etmeden önce lütfen dikkatlice okuyun", "Harap baca dengan saksama sebelum melanjutkan", "Bitte vor dem Fortfahren sorgfältig lesen", "Leia com atenção antes de continuar", "Veuillez lire attentivement avant de continuer")
L("warnMsg", "This script is still in development, you might get banned. Make sure you are using it on your alt account.", "Bu script hala geliştirme aşamasındadır, banlanabilirsiniz. Lütfen yan (alt) hesabınızda kullandığınızdan emin olun.", "Script ini masih dalam pengembangan, akun bisa terkena ban. Pastikan kamu memakainya di akun alt.", "Dieses Script befindet sich noch in der Entwicklung, ein Ban ist möglich. Nutze es nur auf einem Alt-Account.", "Este script ainda está em desenvolvimento, você pode ser banido. Certifique-se de usar em uma conta alt.", "Ce script est encore en développement, vous risquez un bannissement. Utilisez-le sur un compte secondaire (alt).")
L("warnBtn", "Okay", "Tamam", "Oke", "Okay", "Okay", "D'accord")

local function applyScriptLanguage(choice)
    local code = LANG_TO_CODE[choice] or (I18N[choice] and choice) or "EN"
    currentLang = code
    pcall(function()
        Library:SetLanguage((code == "TR" or code == "EN") and code or "EN")
    end)
    refreshAllUITexts()
end

pcall(function()
    Library:SetLanguage((currentLang == "TR" or currentLang == "EN") and currentLang or "EN")
end)

local Window = Library:CreateWindow({
    Title = "ExiumHub",
    Footer = "Ascendia Online",
    Icon = "swords",
    Size = UDim2.fromOffset(820, 550),
    Center = true,
    AutoShow = true,
    Resizable = true,
    ShowSearch = true,
    ShowProfile = true,
    NotifySide = "Right",
    AccountPromo = true,
    WarningNotice = {
        Title = tr("warnTitle"),
        Subtitle = tr("warnSub"),
        Message = tr("warnMsg"),
        Duration = 5,
        ButtonText = tr("warnBtn"),
        Color = "Warning",
    },
})

bindText("section", Window:AddTabSection(tr("secOverview")), "secOverview")
local DashboardTab = bindText("tab", Window:AddTab(tr("tabDashboard"), "home"), "tabDashboard")

bindText("section", Window:AddTabSection(tr("secCombatFarm")), "secCombatFarm")
local CombatTab = bindText("tab", Window:AddTab(tr("tabCombat"), "swords"), "tabCombat")
local WorldTab = bindText("tab", Window:AddTab(tr("tabWorld"), "map"), "tabWorld")

bindText("section", Window:AddTabSection(tr("secMovement")), "secMovement")
local MovementTab = bindText("tab", Window:AddTab(tr("tabMovement"), "wind"), "tabMovement")

bindText("section", Window:AddTabSection(tr("secVisuals")), "secVisuals")
local VisualsTab = bindText("tab", Window:AddTab(tr("tabVisuals"), "eye", { Badge = "3D", BadgeColor = "Accent" }), "tabVisuals")

bindText("section", Window:AddTabSection(tr("secSystem")), "secSystem")
local SettingsTab = bindText("tab", Window:AddTab(tr("tabSettings"), "settings"), "tabSettings")

-- ============================================================================
-- GAME MODULES & DATA DISCOVERY
-- ============================================================================
local Modules = ReplicatedStorage:FindFirstChild("Modules")
local Controllers = Modules and Modules:FindFirstChild("Controllers")
local DataFolder = Modules and Modules:FindFirstChild("Data")
local NetRayRemotes = ReplicatedStorage:FindFirstChild("NetRayRemotes")

local function safeRequire(inst)
    if not inst or not inst:IsA("ModuleScript") then return nil end
    local ok, mod = pcall(require, inst)
    return ok and mod or nil
end

local HitboxController = safeRequire(Controllers and Controllers:FindFirstChild("HitboxController"))
local WeaponController = safeRequire(Controllers and Controllers:FindFirstChild("WeaponController"))
local SkillsController = safeRequire(Controllers and Controllers:FindFirstChild("Skills"))
local CameraShakeMod = safeRequire(Controllers and Controllers:FindFirstChild("CameraShake"))
local BeaconsCtrlMod = safeRequire(Controllers and Controllers:FindFirstChild("Beacons"))
local SettingsCtrlMod = safeRequire(Controllers and Controllers:FindFirstChild("Settings"))
local RaritiesMod = safeRequire(DataFolder and DataFolder:FindFirstChild("Rarities"))
local QuestsDataMod = safeRequire(DataFolder and DataFolder:FindFirstChild("Quests"))
local BeaconsDataMod = safeRequire(DataFolder and DataFolder:FindFirstChild("Beacons"))
local WeaponsDataMod = safeRequire(DataFolder and DataFolder:FindFirstChild("Weapons"))
local HurtboxMod = safeRequire(Modules and Modules:FindFirstChild("Services") and Modules.Services:FindFirstChild("Hurtbox"))
local NetRayMod = safeRequire(Modules and Modules:FindFirstChild("Packages") and Modules.Packages:FindFirstChild("NetRay"))

local QuestChestRF = NetRayRemotes and NetRayRemotes:FindFirstChild("QuestChest_RF")
local BeaconsRF = NetRayRemotes and NetRayRemotes:FindFirstChild("Beacons_RF")
local SellRF = NetRayRemotes and NetRayRemotes:FindFirstChild("Sell_RF")
local BankRF = NetRayRemotes and NetRayRemotes:FindFirstChild("Bank_RF")
local QuestsRF = NetRayRemotes and NetRayRemotes:FindFirstChild("Quests_RF")

local origPlayerAttrs = {
    FreeSprint = LocalPlayer:GetAttribute("FreeSprint"),
    WalkSpeedBonus = LocalPlayer:GetAttribute("WalkSpeedBonus"),
    DashCooldownBonus = LocalPlayer:GetAttribute("DashCooldownBonus"),
    DashSpeedBonus = LocalPlayer:GetAttribute("DashSpeedBonus"),
    DashStaminaBonus = LocalPlayer:GetAttribute("DashStaminaBonus"),
    HideOtherAuras = LocalPlayer:GetAttribute("HideOtherAuras"),
    HideOtherShadows = LocalPlayer:GetAttribute("HideOtherShadows"),
    ShowOtherPets = LocalPlayer:GetAttribute("ShowOtherPets"),
    ItemMagnet = LocalPlayer:GetAttribute("ItemMagnet"),
    EffectsShown = LocalPlayer:GetAttribute("EffectsShown"),
    ShowDamage = LocalPlayer:GetAttribute("ShowDamage"),
    ShowHitEffects = LocalPlayer:GetAttribute("ShowHitEffects"),
    AutoM1 = LocalPlayer:GetAttribute("AutoM1") == true,
}

local lastSyncedGameAutoM1 = nil
local function syncNativeAutoM1(want)
    want = want == true
    if lastSyncedGameAutoM1 == want then return end
    lastSyncedGameAutoM1 = want
    if SettingsCtrlMod and type(SettingsCtrlMod.Set) == "function" then
        pcall(SettingsCtrlMod.Set, "AutoM1", want)
    else
        LocalPlayer:SetAttribute("AutoM1", want)
    end
end

local origJumpState = nil
local function captureJumpState(hum)
    if hum and not origJumpState then
        origJumpState = {
            UseJumpPower = hum.UseJumpPower,
            JumpPower = hum.JumpPower,
            JumpHeight = hum.JumpHeight,
        }
    end
end

local netClientCache = {}
local function netRequest(name, payload)
    if NetRayMod then
        local client = netClientCache[name]
        if not client then
            local okC, c = pcall(function()
                return NetRayMod:RegisterRequestEvent(name, { timeout = 8 })
            end)
            if okC and c and type(c.Request) == "function" then
                client = c
                netClientCache[name] = client
            end
        end
        if client then
            local okP, promise = pcall(function()
                return client:Request(payload)
            end)
            if okP and promise then
                if type(promise.await) == "function" then
                    local okA, res = pcall(function() return promise:await() end)
                    if okA then return true, res end
                elseif type(promise.andThen) == "function" then
                    local done, okRes, val = false, false, nil
                    promise:andThen(function(r) okRes = true; val = r; done = true end)
                        :catch(function(e) okRes = false; val = e; done = true end)
                    local t0 = os.clock()
                    while not done and alive() and (os.clock() - t0) < 9 do
                        task.wait(0.05)
                    end
                    return okRes, val
                end
            end
        end
    end
    local rf = NetRayRemotes and NetRayRemotes:FindFirstChild(name .. "_RF")
    if rf then
        return pcall(rf.InvokeServer, rf, payload)
    end
    return false, "NetRay remote not found: " .. tostring(name)
end

local BOSS_SET = {
    Lazy = true, Kodo = true, Moonfang = true, Tyrant = true, Butcher = true,
    Vorgath = true, Bramwell = true, FireKing = true, KingCrab = true,
    ElderBeholder = true, ArcaneGuardian = true, Vespera = true, Vaelrime = true,
    Skaldris = true, Glacius = true, Igris = true, Escanor = true,
    SunSphinx = true, Varkesh = true, Anubis = true, MinotaurWarlord = true,
    Cerberus = true, Overlord = true, AshenPatriarch = true, WinterKing = true,
}

local ALL_MOB_NAMES = {}
local mobNameSeen = {}

local function addMobId(name)
    if type(name) ~= "string" or name == "" or mobNameSeen[name] then return end
    mobNameSeen[name] = true
    table.insert(ALL_MOB_NAMES, name)
end

local mobsDataFolder = DataFolder and DataFolder:FindFirstChild("Mobs")
if mobsDataFolder then
    for _, c in ipairs(mobsDataFolder:GetChildren()) do
        addMobId(c.Name)
        local okM, mod = pcall(require, c)
        if okM and type(mod) == "table" and (mod.boss == true or mod.Boss == true or mod.IsBoss == true or mod.WorldBoss == true or mod.Tier == "Boss") then
            BOSS_SET[c.Name] = true
        end
    end
end

local aliveFolder = Workspace:FindFirstChild("Alive")
local mobsFolder = aliveFolder and aliveFolder:FindFirstChild("Mobs")
if mobsFolder then
    for _, m in ipairs(mobsFolder:GetChildren()) do
        local base = m.Name:match("^([^%-]+)") or m.Name
        addMobId(base)
    end
end

table.sort(ALL_MOB_NAMES)

local MOB_FILTER_OPTIONS = { "All Mobs", "Bosses Only" }
for _, n in ipairs(ALL_MOB_NAMES) do
    table.insert(MOB_FILTER_OPTIONS, n)
end

local function getMobBaseName(mob)
    if not mob then return "Unknown" end
    local attrName = mob:GetAttribute("MobType") or mob:GetAttribute("MobId") or mob:GetAttribute("MobName") or mob:GetAttribute("Type")
    if type(attrName) == "string" and attrName ~= "" then
        return attrName
    end
    return mob.Name:match("^([^%-]+)") or mob.Name
end

local function isMobBoss(mob, baseName)
    if not mob then return false end
    if mob:GetAttribute("Boss") == true or mob:GetAttribute("IsBoss") == true or mob:GetAttribute("WorldBoss") == true then
        return true
    end
    return BOSS_SET[baseName] == true
end

local function matchesEntityFilter(selectedMap, mob, baseName)
    if type(selectedMap) ~= "table" then return true end
    local hasAny = false
    for _, v in pairs(selectedMap) do
        if v == true then hasAny = true; break end
    end
    if not hasAny then return false end
    if selectedMap["All Mobs"] == true then return true end
    if selectedMap["Bosses Only"] == true and isMobBoss(mob, baseName) then return true end
    return selectedMap[baseName] == true
end

-- ============================================================================
-- 1. DASHBOARD TAB
-- ============================================================================
local fpsStat, pingStat, mobsStat, uptimeStat, fpsBar
local bossDashStats = {}
do
local GamesBox = bindText("groupbox", DashboardTab:AddFullGroupbox(tr("gbGames"), "gamepad-2"), "gbGames")
GamesBox:AddGameShowcase({
    Title = "Supported Games",
    Speed = 44,
    FetchStatuses = true,
})

local AccountBox = bindText("groupbox", DashboardTab:AddLeftGroupbox(tr("gbAccount"), "user"), "gbAccount")
AccountBox:AddExiumAccountCard({
    FetchOnce = true,
    TotalSeconds = 86400,
    DemoSeconds = 82455,
})
fpsStat = bindText("statcard", AccountBox:AddStatCard({ Title = tr("statFps"), Value = "60 FPS", Badge = "SMOOTH", BadgeColor = "Success" }), "statFps")
pingStat = bindText("statcard", AccountBox:AddStatCard({ Title = tr("statPing"), Value = "0 ms", Badge = "ONLINE", BadgeColor = "Info" }), "statPing")
mobsStat = bindText("statcard", AccountBox:AddStatCard({ Title = tr("statMobs"), Value = "0", Badge = "WORLD", BadgeColor = "Accent" }), "statMobs")
uptimeStat = bindText("statcard", AccountBox:AddStatCard({ Title = tr("statUptime"), Value = "00:00", Badge = "LIVE", BadgeColor = "Accent" }), "statUptime")
fpsBar = bindText("progressbar", AccountBox:AddProgressBar(tr("progFps"), { Value = 60, Max = 60 }), "progFps")

local CommunityBox = bindText("groupbox", DashboardTab:AddRightGroupbox(tr("gbCommunity"), "discord"), "gbCommunity")
CommunityBox:AddDiscordCard({
    Title = "ExiumHub Discord",
    Subtitle = "discord.gg/EPd3t39G4m • Support & Updates",
    Invite = "https://discord.gg/EPd3t39G4m",
    Height = 164,
})

local QuickBox = bindText("groupbox", DashboardTab:AddRightGroupbox(tr("gbQuick"), "sparkles"), "gbQuick")
bindText("dropdown", QuickBox:AddDropdown("DemoLang", {
    Text = tr("ddLang"),
    Values = LANG_OPTIONS,
    Default = defaultLangOption,
    Callback = function(langChoice)
        applyScriptLanguage(langChoice)
    end,
}), "ddLang")
bindText("segmented", QuickBox:AddSegmented("QuickTheme", {
    Text = tr("segTheme"),
    Values = { "Exium", "Glass", "Cyberpunk", "Gold" },
    Default = "Exium",
    Callback = function(choice)
        local map = {
            Exium = "Exium",
            Glass = "Exium Liquid Glass",
            Cyberpunk = "Cyberpunk",
            Gold = "Obsidian Gold",
        }
        Library:SetTheme(map[choice] or choice)
    end,
}), "segTheme")

local BossTimersDashBox = bindText("groupbox", DashboardTab:AddLeftGroupbox(tr("gbBossTimers"), "clock"), "gbBossTimers")
do
    local bsRootDash = ReplicatedStorage:FindFirstChild("BossSpawns")
    if bsRootDash then
        local cfgs = bsRootDash:GetChildren()
        table.sort(cfgs, function(a, b) return a.Name < b.Name end)
        for _, cfg in ipairs(cfgs) do
            local label = cfg:GetAttribute("MobType") or cfg.Name
            bossDashStats[cfg.Name] = BossTimersDashBox:AddStatCard({
                Title = tostring(label) .. " (" .. cfg.Name .. ")",
                Value = "CHECKING",
                Badge = "BOSS",
                BadgeColor = "Info",
            })
        end
    end
end
end

-- ============================================================================
-- 2. COMBAT & FARM TAB
-- ============================================================================
local questTeleportBusy = false
local questBoardTrip = {
    active = false,
    boardId = nil,
    boardPos = nil,
    eligible = {},
    playerLevel = 1,
    manualNotify = false,
    startedAt = 0,
    lastPosRefresh = 0,
    takingNow = false,
}

local function isRageKillAuraActive()
    return (Toggles.KillAura and Toggles.KillAura.Value == true)
        and ((Options.KillAuraStyle and Options.KillAuraStyle.Value) == "Rage")
end

local function syncKillAuraRageUiLock()
    local rage = isRageKillAuraActive()
    local autoM1Toggle = Toggles.AutoM1
    if autoM1Toggle then
        if rage then
            if autoM1Toggle.Value then
                autoM1Toggle:SetValue(false, true)
            end
            if type(autoM1Toggle.SetDisabled) == "function" then
                autoM1Toggle:SetDisabled(true)
            end
            syncNativeAutoM1(false)
        else
            if type(autoM1Toggle.SetDisabled) == "function" then
                autoM1Toggle:SetDisabled(SettingsCtrlMod == nil and WeaponController == nil)
            end
            local want = (not questBoardTrip.active)
                and (autoM1Toggle.Value
                    or (Toggles.AutoFarm and Toggles.AutoFarm.Value)
                    or (Toggles.AutoFarmQuest and Toggles.AutoFarmQuest.Value))
            syncNativeAutoM1(want and true or (origPlayerAttrs.AutoM1 == true))
        end
    end
end

local activeQuestCard
do
local AuraBox = bindText("groupbox", CombatTab:AddLeftGroupbox(tr("gbAura"), "swords"), "gbAura")
bindText("toggle", AuraBox:AddToggle("KillAura", {
    Text = tr("togKillAura"),
    Default = false,
    Risky = true,
    Disabled = HitboxController == nil and WeaponController == nil,
    DisabledTooltip = tr("disHitbox"),
    Tooltip = tipFn("tipKillAura"),
    Callback = function()
        syncKillAuraRageUiLock()
    end,
}), "togKillAura", "disHitbox")
bindText("dropdown", AuraBox:AddDropdown("KillAuraStyle", {
    Text = tr("ddKillAuraStyle"),
    Values = { "Safe", "Rage" },
    Default = "Safe",
    Tooltip = tipFn("tipKillAuraStyle"),
    Callback = function()
        syncKillAuraRageUiLock()
    end,
}), "ddKillAuraStyle")
bindText("slider", AuraBox:AddSlider("KillAuraRange", {
    Text = tr("slKillAuraRange"),
    Default = 22,
    Min = 8,
    Max = 28,
    Rounding = 0,
    Tooltip = tipFn("tipKillAuraRange"),
}), "slKillAuraRange")
bindText("dropdown", AuraBox:AddDropdown("KillAuraMode", {
    Text = tr("ddKillAuraMode"),
    Values = { "Mobs Only", "Selected Farm Filter" },
    Default = "Mobs Only",
}), "ddKillAuraMode")
bindText("toggle", AuraBox:AddToggle("AutoM1", {
    Text = tr("togAutoM1"),
    Default = false,
    Disabled = SettingsCtrlMod == nil and WeaponController == nil,
    DisabledTooltip = tr("disAutoM1"),
    Tooltip = tipFn("tipAutoM1"),
    Callback = function(v)
        if isRageKillAuraActive() then
            if v and Toggles.AutoM1 then
                Toggles.AutoM1:SetValue(false, true)
            end
            syncNativeAutoM1(false)
            return
        end
        if v then
            syncNativeAutoM1(true)
        elseif not (Toggles.AutoFarm and Toggles.AutoFarm.Value) and not (Toggles.AutoFarmQuest and Toggles.AutoFarmQuest.Value) then
            syncNativeAutoM1(origPlayerAttrs.AutoM1 == true)
        end
    end,
}), "togAutoM1", "disAutoM1")
bindText("toggle", AuraBox:AddToggle("AutoSkills", {
    Text = tr("togAutoSkills"),
    Default = false,
    Disabled = SkillsController == nil,
    DisabledTooltip = tr("disSkills"),
    Tooltip = tipFn("tipAutoSkills"),
}), "togAutoSkills", "disSkills")
bindText("slider", AuraBox:AddSlider("SkillDelay", {
    Text = tr("slSkillDelay"),
    Default = 0.6,
    Min = 0.2,
    Max = 3.0,
    Rounding = 1,
}), "slSkillDelay")

local FarmBox = bindText("groupbox", CombatTab:AddRightGroupbox(tr("gbFarm"), "bot"), "gbFarm")
bindText("toggle", FarmBox:AddToggle("AutoFarm", {
    Text = tr("togAutoFarm"),
    Default = false,
    Tooltip = tipFn("tipAutoFarm"),
}), "togAutoFarm")
bindText("dropdown", FarmBox:AddDropdown("FarmTargetFilter", {
    Text = tr("ddFarmFilter"),
    Values = MOB_FILTER_OPTIONS,
    Default = { "All Mobs" },
    Multi = true,
    Searchable = true,
}), "ddFarmFilter")
bindText("dropdown", FarmBox:AddDropdown("FarmMode", {
    Text = tr("ddFarmMode"),
    Values = { "Direct Walk", "Circle Strafe (Walk)" },
    Default = "Direct Walk",
}), "ddFarmMode")
bindText("slider", FarmBox:AddSlider("FarmDist", {
    Text = tr("slFarmDist"),
    Default = 8,
    Min = 4,
    Max = 14,
    Rounding = 0,
}), "slFarmDist")
bindText("slider", FarmBox:AddSlider("FarmMaxRange", {
    Text = tr("slFarmMaxRange"),
    Default = 1500,
    Min = 50,
    Max = 4000,
    Rounding = 0,
}), "slFarmMaxRange")
bindText("toggle", FarmBox:AddToggle("FarmAutoEquip", {
    Text = tr("togFarmAutoEquip"),
    Default = true,
}), "togFarmAutoEquip")
bindText("toggle", FarmBox:AddToggle("FarmAvoidAttacks", {
    Text = tr("togFarmAvoid"),
    Default = true,
    Tooltip = tipFn("tipFarmAvoid"),
}), "togFarmAvoid")
bindText("dropdown", FarmBox:AddDropdown("FarmAvoidMode", {
    Text = tr("ddFarmAvoidMode"),
    Values = { "All Attacks (Smart Offset)", "Boss Specials & Projectiles" },
    Default = "All Attacks (Smart Offset)",
    Tooltip = tipFn("tipFarmAvoidMode"),
}), "ddFarmAvoidMode")
bindText("slider", FarmBox:AddSlider("FarmAvoidMargin", {
    Text = tr("slFarmAvoidMargin"),
    Default = 3,
    Min = 1,
    Max = 15,
    Rounding = 0,
}), "slFarmAvoidMargin")

local questBoardList = { "Nearest Board" }
if QuestsDataMod and type(QuestsDataMod.BoardOrder) == "table" then
    for _, b in ipairs(QuestsDataMod.BoardOrder) do
        table.insert(questBoardList, b)
    end
end

local QuestAutoBox = bindText("groupbox", CombatTab:AddRightGroupbox(tr("gbQuests"), "scroll-text"), "gbQuests")
activeQuestCard = bindText("statcard", QuestAutoBox:AddStatCard({ Title = tr("statActiveQuests"), Value = "None", Badge = "0/3", BadgeColor = "Info" }), "statActiveQuests")
bindText("toggle", QuestAutoBox:AddToggle("AutoQuestTake", {
    Text = tr("togAutoQuestTake"),
    Default = false,
    Disabled = QuestsDataMod == nil or QuestsRF == nil,
    DisabledTooltip = tr("disQuests"),
    Tooltip = tipFn("tipAutoQuestTake"),
}), "togAutoQuestTake", "disQuests")
bindText("dropdown", QuestAutoBox:AddDropdown("QuestBoardMode", {
    Text = tr("ddQuestBoardMode"),
    Values = { "Wait Until 3 Done (0/3)", "After Each Quest (< 3)" },
    Default = "Wait Until 3 Done (0/3)",
    Tooltip = tipFn("tipQuestBoardMode"),
}), "ddQuestBoardMode")
bindText("toggle", QuestAutoBox:AddToggle("AutoFarmQuest", {
    Text = tr("togAutoFarmQuest"),
    Default = false,
    Disabled = QuestsDataMod == nil,
    DisabledTooltip = tr("disQuestsMod"),
    Tooltip = tipFn("tipAutoFarmQuest"),
}), "togAutoFarmQuest", "disQuestsMod")
bindText("toggle", QuestAutoBox:AddToggle("QuestUseAura", {
    Text = tr("togQuestUseAura"),
    Default = false,
    Risky = true,
    Tooltip = tipFn("tipQuestUseAura"),
}), "togQuestUseAura")
bindText("dropdown", QuestAutoBox:AddDropdown("QuestBoardSelect", {
    Text = tr("ddQuestBoard"),
    Values = questBoardList,
    Default = "Nearest Board",
}), "ddQuestBoard")
bindText("toggle", QuestAutoBox:AddToggle("IncludeMinibossQuests", {
    Text = tr("togIncludeMiniboss"),
    Default = false,
}), "togIncludeMiniboss")
bindText("button", QuestAutoBox:AddButton({
    Text = tr("btnTakeQuests"),
    Func = function()
        if type(_G.__ExiumAscTakeQuestsNow) == "function" then
            task.spawn(_G.__ExiumAscTakeQuestsNow, true)
        end
    end,
}), "btnTakeQuests")

local RangedBox = bindText("groupbox", CombatTab:AddLeftGroupbox(tr("gbRanged"), "crosshair"), "gbRanged")
bindText("toggle", RangedBox:AddToggle("SilentAim", {
    Text = tr("togSilentAim"),
    Default = false,
    Risky = true,
    Disabled = WeaponController == nil,
    DisabledTooltip = tr("disWeapon"),
    Tooltip = tipFn("tipSilentAim"),
}), "togSilentAim", "disWeapon")
bindText("dropdown", RangedBox:AddDropdown("SilentTargets", {
    Text = tr("ddSilentTargets"),
    Values = { "Mobs Only", "Players Only", "Mobs + Players" },
    Default = "Mobs Only",
}), "ddSilentTargets")
bindText("dropdown", RangedBox:AddDropdown("SilentHitPart", {
    Text = tr("ddSilentHitPart"),
    Values = { "Head", "HumanoidRootPart", "UpperTorso" },
    Default = "Head",
}), "ddSilentHitPart")
bindText("toggle", RangedBox:AddToggle("SilentUseFov", { Text = tr("togSilentFov"), Default = true }), "togSilentFov")
    :AddColorPicker("SilentFovColor", { Default = Color3.fromRGB(255, 80, 80), Title = "Silent FOV Color" })
bindText("slider", RangedBox:AddSlider("SilentFovRadius", { Text = tr("slSilentFovRadius"), Default = 160, Min = 30, Max = 500, Rounding = 0 }), "slSilentFovRadius")
bindText("slider", RangedBox:AddSlider("SilentMaxDist", { Text = tr("slSilentMaxDist"), Default = 600, Min = 50, Max = 1500, Rounding = 0 }), "slSilentMaxDist")
bindText("divider", RangedBox:AddDivider(tr("divUtility")), "divUtility")
bindText("toggle", RangedBox:AddToggle("NoCameraShake", { Text = tr("togNoCamShake"), Default = false }), "togNoCamShake")
bindText("toggle", RangedBox:AddToggle("AntiAFK", { Text = tr("togAntiAfk"), Default = true }), "togAntiAfk")
bindText("toggle", RangedBox:AddToggle("AntiStaff", {
    Text = tr("togAntiStaff"),
    Default = true,
    Tooltip = tipFn("tipAntiStaff"),
    Callback = function(v)
        if v and type(GENV.__ExiumAscScanAllStaff) == "function" then
            task.spawn(GENV.__ExiumAscScanAllStaff)
        end
    end,
}), "togAntiStaff")
bindText("toggle", RangedBox:AddToggle("CrosshairEnabled", { Text = tr("togCrosshair"), Default = false }), "togCrosshair")
    :AddColorPicker("CrosshairColor", { Default = Color3.fromRGB(255, 255, 255), Title = "Crosshair Color" })
bindText("slider", RangedBox:AddSlider("CrosshairSize", { Text = tr("slCrosshairSize"), Default = 8, Min = 3, Max = 24, Rounding = 0 }), "slCrosshairSize")
end

-- ============================================================================
-- 2.5 MOVEMENT TAB
-- ============================================================================
do
local MoveBox = bindText("groupbox", MovementTab:AddLeftGroupbox(tr("gbMove"), "wind"), "gbMove")
bindText("toggle", MoveBox:AddToggle("InfSprint", {
    Text = tr("togInfSprint"),
    Default = false,
    Tooltip = tipFn("tipInfSprint"),
    Callback = function(v)
        LocalPlayer:SetAttribute("FreeSprint", v and true or origPlayerAttrs.FreeSprint)
    end,
}), "togInfSprint")
bindText("toggle", MoveBox:AddToggle("WalkSpeedEnabled", {
    Text = tr("togWalkSpeed"),
    Default = false,
    Risky = true,
    Callback = function(v)
        if not v then
            LocalPlayer:SetAttribute("WalkSpeedBonus", origPlayerAttrs.WalkSpeedBonus)
        end
    end,
}), "togWalkSpeed")
bindText("slider", MoveBox:AddSlider("WalkSpeedBonus", {
    Text = tr("slWalkSpeed"),
    Default = 12,
    Min = 0,
    Max = 45,
    Rounding = 0,
}), "slWalkSpeed")
bindText("toggle", MoveBox:AddToggle("JumpPowerEnabled", {
    Text = tr("togJumpPower"),
    Default = false,
    Risky = true,
    Callback = function(v)
        if not v and origJumpState then
            local char = LocalPlayer.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if hum then
                hum.UseJumpPower = origJumpState.UseJumpPower
                hum.JumpPower = origJumpState.JumpPower
                hum.JumpHeight = origJumpState.JumpHeight
            end
        end
    end,
}), "togJumpPower")
bindText("slider", MoveBox:AddSlider("JumpPowerVal", {
    Text = tr("slJumpPower"),
    Default = 70,
    Min = 30,
    Max = 160,
    Rounding = 0,
}), "slJumpPower")
bindText("toggle", MoveBox:AddToggle("InfJump", {
    Text = tr("togInfJump"),
    Default = false,
    Risky = true,
    Tooltip = tipFn("tipInfJump"),
}), "togInfJump")

local DashBox = bindText("groupbox", MovementTab:AddRightGroupbox(tr("gbDash"), "feather"), "gbDash")
bindText("toggle", DashBox:AddToggle("ReduceDashCD", {
    Text = tr("togReduceDash"),
    Default = false,
    Risky = true,
    Tooltip = tipFn("tipReduceDash"),
    Callback = function(v)
        if not v then
            LocalPlayer:SetAttribute("DashCooldownBonus", origPlayerAttrs.DashCooldownBonus)
            LocalPlayer:SetAttribute("DashSpeedBonus", origPlayerAttrs.DashSpeedBonus)
            LocalPlayer:SetAttribute("DashStaminaBonus", origPlayerAttrs.DashStaminaBonus)
        end
    end,
}), "togReduceDash")
bindText("slider", DashBox:AddSlider("DashCooldownReduction", {
    Text = tr("slDashCd"),
    Default = 60,
    Min = 10,
    Max = 80,
    Rounding = 0,
    Suffix = "%",
}), "slDashCd")
bindText("slider", DashBox:AddSlider("DashSpeedBonusVal", {
    Text = tr("slDashSpeed"),
    Default = 20,
    Min = 0,
    Max = 100,
    Rounding = 0,
    Suffix = "%",
}), "slDashSpeed")
bindText("divider", DashBox:AddDivider(tr("divCombatMob")), "divCombatMob")
bindText("toggle", DashBox:AddToggle("NoSlowdown", {
    Text = tr("togNoSlowdown"),
    Default = false,
    Risky = true,
    Tooltip = tipFn("tipNoSlowdown"),
}), "togNoSlowdown")
end

-- ============================================================================
-- 3. WORLD & TELEPORTS TAB
-- ============================================================================
local beaconList = {}
local safeTeleportTo, bankStatCard
do
local beaconSeen = {}
if BeaconsDataMod and type(BeaconsDataMod.Order) == "table" then
    for _, id in ipairs(BeaconsDataMod.Order) do
        local info = BeaconsDataMod.List and BeaconsDataMod.List[id]
        if info and not info.Stop and not beaconSeen[id] then
            beaconSeen[id] = true
            table.insert(beaconList, id)
        end
    end
end
local beaconRoot = Workspace:FindFirstChild("Beacons")
if beaconRoot then
    for _, b in ipairs(beaconRoot:GetChildren()) do
        local info = BeaconsDataMod and BeaconsDataMod.List and BeaconsDataMod.List[b.Name]
        local isStop = (info and info.Stop == true) or (b:GetAttribute("Stop") == true)
        if not isStop and not beaconSeen[b.Name] then
            beaconSeen[b.Name] = true
            table.insert(beaconList, b.Name)
        end
    end
end
if #beaconList == 0 then beaconList = { "Town", "Beach", "Plateau", "TowerGate" } end

local bossSpawnList = {}
local bsRoot = ReplicatedStorage:FindFirstChild("BossSpawns")
if bsRoot then
    for _, b in ipairs(bsRoot:GetChildren()) do
        table.insert(bossSpawnList, b.Name)
    end
end
table.sort(bossSpawnList)
if #bossSpawnList == 0 then bossSpawnList = { "Lazy_Arena", "Kodo_Clearing", "Moonfang", "Tyrant_Cove", "Butcher_Plateau" } end

function safeTeleportTo(pos)
    local char = LocalPlayer.Character
    local hrp = char and (char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart)
    if not hrp then return false end
    hrp.CFrame = CFrame.new(pos + Vector3.new(0, 4, 0))
    return true
end

local TpBox = bindText("groupbox", WorldTab:AddRightGroupbox(tr("gbTeleports"), "map-pin"), "gbTeleports")
bindText("dropdown", TpBox:AddDropdown("TpBeaconSelect", {
    Text = tr("ddTpBeacon"),
    Values = beaconList,
    Default = beaconList[1],
}), "ddTpBeacon")
bindText("button", TpBox:AddButton({
    Text = tr("btnTpBeacon"),
    Risky = true,
    Func = function()
        local name = Options.TpBeaconSelect and Options.TpBeaconSelect.Value
        local br = Workspace:FindFirstChild("Beacons")
        local target = br and name and br:FindFirstChild(name)
        if target then
            local ok, piv = pcall(function() return target:GetPivot().Position end)
            if ok and piv and piv.Magnitude > 5 then
                safeTeleportTo(piv)
                Library:Notify({ Title = tr("notTpTitle"), Description = tr("notTpBeaconOk", tostring(name)), Type = "Success", Time = 2 })
                return
            end
        end
        Library:Notify({ Title = tr("notTpTitle"), Description = tr("notTpBeaconFail"), Type = "Warning", Time = 2 })
    end,
}), "btnTpBeacon")

bindText("dropdown", TpBox:AddDropdown("TpBossSelect", {
    Text = tr("ddTpBoss"),
    Values = bossSpawnList,
    Default = bossSpawnList[1],
}), "ddTpBoss")
bindText("button", TpBox:AddButton({
    Text = tr("btnTpBoss"),
    Risky = true,
    Func = function()
        local name = Options.TpBossSelect and Options.TpBossSelect.Value
        local bs = ReplicatedStorage:FindFirstChild("BossSpawns")
        local cfg = bs and name and bs:FindFirstChild(name)
        local pos = cfg and (cfg:GetAttribute("Position") or cfg:GetAttribute("SpawnPosition") or cfg:GetAttribute("Center"))
        if typeof(pos) == "Vector3" then
            safeTeleportTo(pos)
            Library:Notify({ Title = tr("notTpTitle"), Description = tr("notTpBossOk", tostring(name)), Type = "Success", Time = 2 })
            return
        end
        -- Fallback: check live mob matching boss name
        local mobs = Workspace:FindFirstChild("Alive") and Workspace.Alive:FindFirstChild("Mobs")
        if mobs and name then
            local keyWord = string.lower((name:match("^([^_]+)") or name))
            for _, m in ipairs(mobs:GetChildren()) do
                if string.find(string.lower(m.Name), keyWord, 1, true) then
                    local okP, piv = pcall(function() return m:GetPivot().Position end)
                    if okP and piv then
                        safeTeleportTo(piv)
                        Library:Notify({ Title = tr("notTpTitle"), Description = tr("notTpBossMobOk", tostring(m.Name)), Type = "Success", Time = 2 })
                        return
                    end
                end
            end
        end
        Library:Notify({ Title = tr("notTpTitle"), Description = tr("notTpBossFail"), Type = "Warning", Time = 2 })
    end,
}), "btnTpBoss")

bindText("button", TpBox:AddButton({
    Text = tr("btnTpChest"),
    Risky = true,
    Func = function()
        local qc = Workspace:FindFirstChild("QuestChests")
        local hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if not qc or not hrp then return end
        local bestPos, bestD = nil, math.huge
        for _, ch in ipairs(qc:GetChildren()) do
            if ch:GetAttribute("OwnerUserId") == LocalPlayer.UserId
                and ch:GetAttribute("OpenedAt") == nil
                and ch:GetAttribute("Gone") ~= true
            then
                local ok, p = pcall(function() return ch:GetPivot().Position end)
                if ok and p then
                    local d = (p - hrp.Position).Magnitude
                    if d < bestD then bestD = d; bestPos = p end
                end
            end
        end
        if bestPos then
            safeTeleportTo(bestPos)
            Library:Notify({ Title = tr("notTpTitle"), Description = tr("notTpChestOk", math.floor(bestD)), Type = "Success", Time = 2 })
        else
            Library:Notify({ Title = tr("notTpTitle"), Description = tr("notTpChestFail"), Type = "Warning", Time = 2 })
        end
    end,
}), "btnTpChest")

local LootBox = bindText("groupbox", WorldTab:AddRightGroupbox(tr("gbLoot"), "package"), "gbLoot")
bindText("toggle", LootBox:AddToggle("AutoOpenChests", {
    Text = tr("togAutoOpenChests"),
    Default = false,
    Disabled = QuestChestRF == nil,
    DisabledTooltip = tr("disChestRf"),
    Tooltip = tipFn("tipAutoOpenChests"),
}), "togAutoOpenChests", "disChestRf")
bindText("toggle", LootBox:AddToggle("AutoCollectDrops", {
    Text = tr("togAutoCollectDrops"),
    Default = false,
    Tooltip = tipFn("tipAutoCollectDrops"),
}), "togAutoCollectDrops")
bindText("slider", LootBox:AddSlider("LootMaxDist", {
    Text = tr("slLootMaxDist"),
    Default = 180,
    Min = 30,
    Max = 500,
    Rounding = 0,
}), "slLootMaxDist")
bindText("slider", LootBox:AddSlider("LootSafeEnemyRadius", {
    Text = tr("slLootSafeDist"),
    Default = 35,
    Min = 0,
    Max = 80,
    Rounding = 0,
    Tooltip = tipFn("tipLootSafeDist"),
}), "slLootSafeDist")

local BeaconBox = bindText("groupbox", WorldTab:AddLeftGroupbox(tr("gbBeacon"), "sparkles"), "gbBeacon")
bindText("dropdown", BeaconBox:AddDropdown("AttuneBeaconSelect", {
    Text = tr("ddAttuneBeacon"),
    Values = beaconList,
    Default = beaconList[1],
}), "ddAttuneBeacon")
bindText("toggle", BeaconBox:AddToggle("TpIfBeaconFar", {
    Text = tr("togTpBeforeAttune"),
    Default = false,
    Risky = true,
    Tooltip = tipFn("tipTpBeforeAttune"),
}), "togTpBeforeAttune")
bindText("button", BeaconBox:AddButton(tr("btnAttuneOne"), function()
    if type(_G.__ExiumAscAttuneBeacon) == "function" then
        task.spawn(_G.__ExiumAscAttuneBeacon, Options.AttuneBeaconSelect and Options.AttuneBeaconSelect.Value)
    end
end), "btnAttuneOne")
bindText("button", BeaconBox:AddButton(tr("btnAttuneAll"), function()
    if type(_G.__ExiumAscAttuneAllBeacons) == "function" then
        task.spawn(_G.__ExiumAscAttuneAllBeacons)
    end
end), "btnAttuneAll")

local MerchBox = bindText("groupbox", WorldTab:AddLeftGroupbox(tr("gbMerch"), "coins"), "gbMerch")
bindText("dropdown", MerchBox:AddDropdown("SellRarityFilter", {
    Text = tr("ddSellRarity"),
    Values = { "Common", "Uncommon", "Rare", "Epic", "Legendary" },
    Default = { "Common", "Uncommon" },
    Multi = true,
    Tooltip = tipFn("tipSellRarity"),
}), "ddSellRarity")
bindText("dropdown", MerchBox:AddDropdown("SellCategoryFilter", {
    Text = tr("ddSellCat"),
    Values = { "All", "Weapons", "Armor", "Accessories" },
    Default = "All",
}), "ddSellCat")
bindText("button", MerchBox:AddButton(tr("btnQuickSell"), function()
    if type(_G.__ExiumAscQuickSell) == "function" then
        task.spawn(_G.__ExiumAscQuickSell, true)
    end
end), "btnQuickSell")
bindText("toggle", MerchBox:AddToggle("AutoSellJunk", {
    Text = tr("togAutoSell"),
    Default = false,
    Disabled = SellRF == nil,
    DisabledTooltip = tr("disSell"),
    Tooltip = tipFn("tipAutoSell"),
}), "togAutoSell", "disSell")
bindText("slider", MerchBox:AddSlider("AutoSellInterval", {
    Text = tr("slAutoSellInt"),
    Default = 6,
    Min = 2,
    Max = 30,
    Rounding = 0,
}), "slAutoSellInt")
bindText("divider", MerchBox:AddDivider(tr("divBank")), "divBank")
bankStatCard = bindText("statcard", MerchBox:AddStatCard({ Title = tr("statBankCap"), Value = "? / ?", Badge = "BANK", BadgeColor = "Info" }), "statBankCap")
bindText("button", MerchBox:AddButton(tr("btnRefreshBank"), function()
    if type(_G.__ExiumAscRefreshBank) == "function" then
        task.spawn(_G.__ExiumAscRefreshBank, true)
    end
end), "btnRefreshBank")
bindText("button", MerchBox:AddButton(tr("btnDepositMats"), function()
    if type(_G.__ExiumAscDepositMaterials) == "function" then
        task.spawn(_G.__ExiumAscDepositMaterials)
    end
end), "btnDepositMats")
end

-- ============================================================================
-- 4. VISUALS TAB (Live 3D Preview + Player ESP + Mob & Boss ESP + World ESP)
-- ============================================================================
local charPreview, savedLightSnapshot, savedTimeBeforeToggle, origDisabledFx, restoreDisabledFx
do
local StickyPreviewBox = bindText("groupbox", VisualsTab:AddStickyRightPanel(tr("gbPreview"), "user", 272), "gbPreview")
charPreview = StickyPreviewBox:AddCharacterPreview({
    Height = 305,
    AutoRotate = true,
    BoxStyle = "Corner Box",
    BoxFill = true,
    BoxFillAlpha = 0.88,
    ShowName = true,
    ShowHealth = true,
    ShowHealthText = true,
    ShowArmor = false,
    ShowDistance = true,
    ShowTool = true,
    ShowHeadDot = false,
    ShowSkeleton = false,
    ShowTracer = false,
    ShowGlow = true,
    GlowStyle = "Glow Shell",
    GlowTransparency = 0.55,
})
bindText("toggle", StickyPreviewBox:AddToggle("PrevAutoSpin", {
    Text = tr("togPrevSpin"),
    Default = true,
    Callback = function(v) charPreview:SetPreviewOptions({ AutoRotate = v }) end,
}), "togPrevSpin")
bindText("button", StickyPreviewBox:AddButton(tr("btnPrevRefresh"), function()
    charPreview:RefreshCharacter()
    Library:Notify({ Title = tr("notPrevTitle"), Description = tr("notPrevDesc"), Type = "Info", Time = 2 })
end), "btnPrevRefresh")

local PlayerEspBox = bindText("groupbox", VisualsTab:AddLeftGroupbox(tr("gbPlayerEsp"), "eye"), "gbPlayerEsp")
bindText("toggle", PlayerEspBox:AddToggle("PlayerESPEnabled", { Text = tr("togPlayerEsp"), Default = false }), "togPlayerEsp")
bindText("segmented", PlayerEspBox:AddSegmented("EspBoxStyle", {
    Text = tr("segBoxStyle"),
    Values = { "Off", "2D Box", "Corner Box" },
    Default = "Corner Box",
    Callback = function(v) charPreview:SetPreviewOptions({ BoxStyle = v }) end,
}), "segBoxStyle")
bindText("toggle", PlayerEspBox:AddToggle("EspBoxFill", {
    Text = tr("togBoxFill"),
    Default = true,
    Callback = function(v) charPreview:SetPreviewOptions({ BoxFill = v }) end,
}), "togBoxFill"):AddColorPicker("EspBoxColor", {
    Default = Color3.fromRGB(99, 102, 241),
    Title = "Box Color",
    Callback = function(c) charPreview:SetPreviewOptions({ Color = c }) end,
})
bindText("slider", PlayerEspBox:AddSlider("EspBoxFillAlpha", {
    Text = tr("slBoxAlpha"),
    Default = 88,
    Min = 30,
    Max = 96,
    Rounding = 0,
    Suffix = "%",
    Callback = function(v) charPreview:SetPreviewOptions({ BoxFillAlpha = v / 100 }) end,
}), "slBoxAlpha")
bindText("toggle", PlayerEspBox:AddToggle("EspGlow", {
    Text = tr("togPlayerGlow"),
    Default = false,
    Callback = function(v) charPreview:SetPreviewOptions({ Glow = v }) end,
}), "togPlayerGlow"):AddColorPicker("EspGlowColor", {
    Default = Color3.fromRGB(99, 102, 241),
    Title = "Glow Color",
    Callback = function(c) charPreview:SetPreviewOptions({ GlowColor = c }) end,
})
bindText("dropdown", PlayerEspBox:AddDropdown("EspGlowStyle", {
    Text = tr("ddGlowStyle"),
    Values = { "Glow Shell", "Solid Chams", "ForceField" },
    Default = "Glow Shell",
    Callback = function(v) charPreview:SetPreviewOptions({ GlowStyle = v }) end,
}), "ddGlowStyle")
bindText("slider", PlayerEspBox:AddSlider("EspGlowAlpha", {
    Text = tr("slGlowAlpha"),
    Default = 55,
    Min = 15,
    Max = 90,
    Rounding = 0,
    Suffix = "%",
    Callback = function(v) charPreview:SetPreviewOptions({ GlowTransparency = v / 100 }) end,
}), "slGlowAlpha")
bindText("divider", PlayerEspBox:AddDivider(tr("divElements")), "divElements")
bindText("toggle", PlayerEspBox:AddToggle("EspName", {
    Text = tr("espName"),
    Default = true,
    Callback = function(v) charPreview:SetPreviewOptions({ Name = v }) end,
}), "espName"):AddColorPicker("EspNameColor", {
    Default = Color3.fromRGB(255, 255, 255),
    Title = "Name Color",
    Callback = function(c) charPreview:SetPreviewOptions({ NameColor = c }) end,
})
bindText("toggle", PlayerEspBox:AddToggle("EspHealth", {
    Text = tr("espHp"),
    Default = true,
    Callback = function(v) charPreview:SetPreviewOptions({ Health = v }) end,
}), "espHp")
bindText("toggle", PlayerEspBox:AddToggle("EspHealthText", {
    Text = tr("espHpText"),
    Default = true,
    Callback = function(v) charPreview:SetPreviewOptions({ HealthText = v }) end,
}), "espHpText")
bindText("toggle", PlayerEspBox:AddToggle("EspDistance", {
    Text = tr("espDist"),
    Default = true,
    Callback = function(v) charPreview:SetPreviewOptions({ Distance = v }) end,
}), "espDist")
bindText("toggle", PlayerEspBox:AddToggle("EspTool", {
    Text = tr("espTool"),
    Default = true,
    Callback = function(v) charPreview:SetPreviewOptions({ Tool = v }) end,
}), "espTool")
bindText("toggle", PlayerEspBox:AddToggle("EspSkeleton", {
    Text = tr("espSkel"),
    Default = false,
    Callback = function(v) charPreview:SetPreviewOptions({ Skeleton = v }) end,
}), "espSkel"):AddColorPicker("EspSkeletonColor", {
    Default = Color3.fromRGB(0, 235, 255),
    Title = "Skeleton Color",
    Callback = function(c) charPreview:SetPreviewOptions({ SkeletonColor = c }) end,
})
bindText("toggle", PlayerEspBox:AddToggle("EspHeadDot", {
    Text = tr("espHeadDot"),
    Default = false,
    Callback = function(v) charPreview:SetPreviewOptions({ HeadDot = v }) end,
}), "espHeadDot")
bindText("toggle", PlayerEspBox:AddToggle("EspTracer", {
    Text = tr("espTracer"),
    Default = false,
    Callback = function(v) charPreview:SetPreviewOptions({ Tracer = v }) end,
}), "espTracer"):AddColorPicker("EspTracerColor", {
    Default = Color3.fromRGB(255, 95, 95),
    Title = "Tracer Color",
    Callback = function(c) charPreview:SetPreviewOptions({ TracerColor = c }) end,
})
bindText("segmented", PlayerEspBox:AddSegmented("EspTracerOrigin", {
    Text = tr("segTracerOrigin"),
    Values = { "Bottom", "Center", "Mouse" },
    Default = "Bottom",
    Callback = function(v) charPreview:SetPreviewOptions({ TracerOrigin = v }) end,
}), "segTracerOrigin")
bindText("slider", PlayerEspBox:AddSlider("PlayerEspMaxDist", { Text = tr("slMaxDist"), Default = 1200, Min = 100, Max = 3500, Rounding = 0 }), "slMaxDist")

-- MOB & BOSS ESP (Full Player-ESP style + Target Multi-Dropdown)
local MobEspBox = bindText("groupbox", VisualsTab:AddLeftGroupbox(tr("gbMobEsp"), "skull"), "gbMobEsp")
bindText("toggle", MobEspBox:AddToggle("MobESPEnabled", { Text = tr("togMobEsp"), Default = false }), "togMobEsp")
bindText("dropdown", MobEspBox:AddDropdown("MobEspFilter", {
    Text = tr("ddMobFilter"),
    Values = MOB_FILTER_OPTIONS,
    Default = { "All Mobs" },
    Multi = true,
    Searchable = true,
    Tooltip = tipFn("tipMobFilter"),
}), "ddMobFilter")
bindText("toggle", MobEspBox:AddToggle("MobBossHighlight", {
    Text = tr("togBossGold"),
    Default = true,
}), "togBossGold"):AddColorPicker("MobBossColor", {
    Default = Color3.fromRGB(255, 200, 60),
    Title = "Boss Color",
})
bindText("segmented", MobEspBox:AddSegmented("MobEspBoxStyle", {
    Text = tr("segBoxStyle"),
    Values = { "Off", "2D Box", "Corner Box" },
    Default = "Corner Box",
}), "segBoxStyle")
bindText("toggle", MobEspBox:AddToggle("MobEspBoxFill", {
    Text = tr("togBoxFill"),
    Default = true,
}), "togBoxFill"):AddColorPicker("MobEspColor", {
    Default = Color3.fromRGB(255, 90, 90),
    Title = "Mob Box Color",
})
bindText("slider", MobEspBox:AddSlider("MobEspBoxFillAlpha", {
    Text = tr("slBoxAlpha"),
    Default = 88,
    Min = 30,
    Max = 96,
    Rounding = 0,
    Suffix = "%",
}), "slBoxAlpha")
bindText("toggle", MobEspBox:AddToggle("MobEspGlow", {
    Text = tr("togMobGlow"),
    Default = false,
}), "togMobGlow"):AddColorPicker("MobEspGlowColor", {
    Default = Color3.fromRGB(255, 90, 90),
    Title = "Mob Glow Color",
})
bindText("dropdown", MobEspBox:AddDropdown("MobEspGlowStyle", {
    Text = tr("ddGlowStyle"),
    Values = { "Glow Shell", "Solid Chams", "ForceField" },
    Default = "Glow Shell",
}), "ddGlowStyle")
bindText("slider", MobEspBox:AddSlider("MobEspGlowAlpha", {
    Text = tr("slGlowAlpha"),
    Default = 55,
    Min = 15,
    Max = 90,
    Rounding = 0,
    Suffix = "%",
}), "slGlowAlpha")
bindText("divider", MobEspBox:AddDivider(tr("divElements")), "divElements")
bindText("toggle", MobEspBox:AddToggle("MobEspName", {
    Text = tr("espName"),
    Default = true,
}), "espName"):AddColorPicker("MobEspNameColor", {
    Default = Color3.fromRGB(255, 235, 200),
    Title = "Mob Name Color",
})
bindText("toggle", MobEspBox:AddToggle("MobEspHealth", { Text = tr("espHp"), Default = true }), "espHp")
bindText("toggle", MobEspBox:AddToggle("MobEspHealthText", { Text = tr("espHpText"), Default = true }), "espHpText")
bindText("toggle", MobEspBox:AddToggle("MobEspDistance", { Text = tr("espDist"), Default = true }), "espDist")
bindText("toggle", MobEspBox:AddToggle("MobEspSkeleton", {
    Text = tr("espSkel"),
    Default = false,
}), "espSkel"):AddColorPicker("MobEspSkeletonColor", {
    Default = Color3.fromRGB(255, 160, 60),
    Title = "Mob Skeleton Color",
})
bindText("toggle", MobEspBox:AddToggle("MobEspHeadDot", { Text = tr("espHeadDot"), Default = false }), "espHeadDot")
bindText("toggle", MobEspBox:AddToggle("MobEspTracer", {
    Text = tr("espTracer"),
    Default = false,
}), "espTracer"):AddColorPicker("MobEspTracerColor", {
    Default = Color3.fromRGB(255, 110, 110),
    Title = "Mob Tracer Color",
})
bindText("segmented", MobEspBox:AddSegmented("MobEspTracerOrigin", {
    Text = tr("segTracerOrigin"),
    Values = { "Bottom", "Center", "Mouse" },
    Default = "Bottom",
}), "segTracerOrigin")
bindText("slider", MobEspBox:AddSlider("MobEspMaxDist", { Text = tr("slMaxDist"), Default = 1200, Min = 100, Max = 3500, Rounding = 0 }), "slMaxDist")

local WorldEspBox = bindText("groupbox", VisualsTab:AddRightGroupbox(tr("gbWorldEsp"), "radar"), "gbWorldEsp")
bindText("toggle", WorldEspBox:AddToggle("ChestESP", { Text = tr("togChestEsp"), Default = false }), "togChestEsp")
    :AddColorPicker("ChestColor", { Default = Color3.fromRGB(255, 215, 70), Title = "Chest Color" })
bindText("toggle", WorldEspBox:AddToggle("DropESP", { Text = tr("togDropEsp"), Default = false }), "togDropEsp")
    :AddColorPicker("DropColor", { Default = Color3.fromRGB(100, 255, 175), Title = "Drop Color" })
bindText("toggle", WorldEspBox:AddToggle("BeaconESP", { Text = tr("togBeaconEsp"), Default = false }), "togBeaconEsp")
    :AddColorPicker("BeaconColor", { Default = Color3.fromRGB(110, 200, 255), Title = "Beacon Color" })
bindText("toggle", WorldEspBox:AddToggle("BossSpawnESP", { Text = tr("togBossSpawnEsp"), Default = false }), "togBossSpawnEsp")
    :AddColorPicker("BossSpawnColor", { Default = Color3.fromRGB(255, 120, 210), Title = "Boss Spawn Color" })
bindText("slider", WorldEspBox:AddSlider("WorldEspMaxDist", { Text = tr("slWorldMaxDist"), Default = 1500, Min = 100, Max = 4000, Rounding = 0 }), "slWorldMaxDist")

savedLightSnapshot = nil
savedTimeBeforeToggle = nil

local WorldLightBox = bindText("groupbox", VisualsTab:AddRightGroupbox(tr("gbLight"), "sun"), "gbLight")
bindText("toggle", WorldLightBox:AddToggle("NoFog", {
    Text = tr("togNoFog"),
    Default = false,
    Callback = function(v)
        if not v then
            pcall(function()
                Lighting.FogEnd = origLighting.FogEnd
                Lighting.FogStart = origLighting.FogStart
                local atm = Lighting:FindFirstChildOfClass("Atmosphere")
                if atm then
                    atm.Density = origLighting.AtmDensity
                    atm.Haze = origLighting.AtmHaze
                end
            end)
        end
    end,
}), "togNoFog")
bindText("toggle", WorldLightBox:AddToggle("Fullbright", {
    Text = tr("togFullbright"),
    Default = false,
    Callback = function(v)
        if v then
            savedLightSnapshot = {
                Brightness = Lighting.Brightness,
                GlobalShadows = Lighting.GlobalShadows,
                Ambient = Lighting.Ambient,
                OutdoorAmbient = Lighting.OutdoorAmbient,
            }
        elseif savedLightSnapshot then
            pcall(function()
                Lighting.Brightness = savedLightSnapshot.Brightness
                Lighting.GlobalShadows = savedLightSnapshot.GlobalShadows
                Lighting.Ambient = savedLightSnapshot.Ambient
                Lighting.OutdoorAmbient = savedLightSnapshot.OutdoorAmbient
            end)
            savedLightSnapshot = nil
        end
    end,
}), "togFullbright")
bindText("toggle", WorldLightBox:AddToggle("RemoveGrass", {
    Text = tr("togRemoveGrass"),
    Default = false,
    Callback = function(v)
        applyGrassRemoval(v)
    end,
}), "togRemoveGrass")
bindText("toggle", WorldLightBox:AddToggle("TimeChanger", {
    Text = tr("togTimeChanger"),
    Default = false,
    Callback = function(v)
        if v then
            savedTimeBeforeToggle = Lighting.ClockTime
            if Options.TimeValue then
                Lighting.ClockTime = Options.TimeValue.Value
            end
        else
            Lighting.ClockTime = savedTimeBeforeToggle or origLighting.ClockTime
            savedTimeBeforeToggle = nil
        end
    end,
}), "togTimeChanger")
bindText("slider", WorldLightBox:AddSlider("TimeValue", { Text = tr("slClockTime"), Default = 12, Min = 0, Max = 24, Rounding = 1 }), "slClockTime")

local QolVisualsBox = bindText("groupbox", VisualsTab:AddRightGroupbox(tr("gbQol"), "sparkles"), "gbQol")
bindText("toggle", QolVisualsBox:AddToggle("HideOtherAuras", {
    Text = tr("togHideAuras"),
    Default = origPlayerAttrs.HideOtherAuras == true,
    Callback = function(v)
        LocalPlayer:SetAttribute("HideOtherAuras", v)
    end,
}), "togHideAuras")
bindText("toggle", QolVisualsBox:AddToggle("HideOtherShadows", {
    Text = tr("togHideShadows"),
    Default = origPlayerAttrs.HideOtherShadows == true,
    Callback = function(v)
        LocalPlayer:SetAttribute("HideOtherShadows", v)
    end,
}), "togHideShadows")
bindText("toggle", QolVisualsBox:AddToggle("HideOtherPets", {
    Text = tr("togHidePets"),
    Default = origPlayerAttrs.ShowOtherPets == false,
    Callback = function(v)
        LocalPlayer:SetAttribute("ShowOtherPets", not v)
    end,
}), "togHidePets")
bindText("toggle", QolVisualsBox:AddToggle("AttrItemMagnet", {
    Text = tr("togItemMagnet"),
    Default = origPlayerAttrs.ItemMagnet == true,
    Callback = function(v)
        LocalPlayer:SetAttribute("ItemMagnet", v)
    end,
}), "togItemMagnet")
bindText("divider", QolVisualsBox:AddDivider(tr("divAnimFx")), "divAnimFx")
bindText("toggle", QolVisualsBox:AddToggle("DisableAttackAnim", {
    Text = tr("togDisableAnim"),
    Default = false,
    Tooltip = tipFn("tipDisableAnim"),
    Callback = function(v)
        if not v then
            local char = LocalPlayer.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            local anim = hum and hum:FindFirstChildOfClass("Animator")
            if anim then
                for _, trk in ipairs(anim:GetPlayingAnimationTracks()) do
                    if trk.Priority.Value >= Enum.AnimationPriority.Action.Value then
                        pcall(trk.AdjustWeight, trk, 1, 0)
                    end
                end
            end
        end
    end,
}), "togDisableAnim")
origDisabledFx = setmetatable({}, { __mode = "k" })
function restoreDisabledFx()
    for desc, wasOn in pairs(origDisabledFx) do
        if desc and desc.Parent then
            pcall(function() desc.Enabled = wasOn end)
        end
    end
    table.clear(origDisabledFx)
end

bindText("toggle", QolVisualsBox:AddToggle("DisableCombatVfx", {
    Text = tr("togDisableVfx"),
    Default = false,
    Tooltip = tipFn("tipDisableVfx"),
    Callback = function(v)
        if not v then
            restoreDisabledFx()
        end
    end,
}), "togDisableVfx")
bindText("toggle", QolVisualsBox:AddToggle("HideDamageNumbers", {
    Text = tr("togHideDmg"),
    Default = origPlayerAttrs.ShowDamage == false,
    Callback = function(v)
        LocalPlayer:SetAttribute("ShowDamage", not v)
    end,
}), "togHideDmg")
bindText("toggle", QolVisualsBox:AddToggle("HideHitEffects", {
    Text = tr("togHideHitFx"),
    Default = origPlayerAttrs.ShowHitEffects == false,
    Callback = function(v)
        LocalPlayer:SetAttribute("ShowHitEffects", not v)
    end,
}), "togHideHitFx")
bindText("dropdown", QolVisualsBox:AddDropdown("EffectsFilterMode", {
    Text = tr("ddVfxFilter"),
    Values = { "Show all", "Hide other players", "Hide bosses", "Hide other players and bosses", "Hide all" },
    Default = (type(origPlayerAttrs.EffectsShown) == "string" and origPlayerAttrs.EffectsShown) or "Show all",
    Callback = function(v)
        LocalPlayer:SetAttribute("EffectsShown", v)
    end,
}), "ddVfxFilter")
bindText("divider", QolVisualsBox:AddDivider(tr("divBossTimers")), "divBossTimers")
bindText("toggle", QolVisualsBox:AddToggle("BossTimerHud", {
    Text = tr("togBossHud"),
    Default = false,
    Tooltip = tipFn("tipBossHud"),
}), "togBossHud")
bindText("slider", QolVisualsBox:AddSlider("BossHudPosY", {
    Text = tr("slBossHudY"),
    Default = 140,
    Min = 40,
    Max = 600,
    Rounding = 0,
}), "slBossHudY")
end

-- ============================================================================
-- 5. SETTINGS TAB (Demo.lua Clone + HUD Overlays)
-- ============================================================================
local function cleanupAll()
    if not alive() then return end
    GENV.__ExiumAscendiaGen = GENV.__ExiumAscendiaGen + 1

    for i = #cleanups, 1, -1 do
        pcall(cleanups[i])
        cleanups[i] = nil
    end
    for _, d in ipairs(drawings) do
        pcall(function() d:Remove() end)
    end
    table.clear(drawings)
    for _, h in pairs(entityHighlights) do
        pcall(function() h:Destroy() end)
    end
    table.clear(entityHighlights)

    pcall(function()
        for k, origVal in pairs(origPlayerAttrs) do
            if k == "AutoM1" then
                if lastSyncedGameAutoM1 ~= nil then
                    if SettingsCtrlMod and type(SettingsCtrlMod.Set) == "function" then
                        pcall(SettingsCtrlMod.Set, "AutoM1", origVal == true)
                    else
                        LocalPlayer:SetAttribute("AutoM1", origVal == true)
                    end
                end
            else
                LocalPlayer:SetAttribute(k, origVal)
            end
        end
        do
            local char = LocalPlayer.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if hum then
                pcall(function() hum:Move(Vector3.zero, false) end)
            end
        end
        restoreDisabledFx()
        if origJumpState then
            local char = LocalPlayer.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if hum then
                hum.UseJumpPower = origJumpState.UseJumpPower
                hum.JumpPower = origJumpState.JumpPower
                hum.JumpHeight = origJumpState.JumpHeight
            end
        end
        applyGrassRemoval(false)
        setTerrainGrass(origTerrainDec)
        Lighting.ClockTime = savedTimeBeforeToggle or origLighting.ClockTime
        Lighting.Brightness = origLighting.Brightness
        Lighting.GlobalShadows = origLighting.GlobalShadows
        Lighting.Ambient = origLighting.Ambient
        Lighting.OutdoorAmbient = origLighting.OutdoorAmbient
        Lighting.FogEnd = origLighting.FogEnd
        Lighting.FogStart = origLighting.FogStart
        local atm = Lighting:FindFirstChildOfClass("Atmosphere")
        if atm then
            atm.Density = origLighting.AtmDensity
            atm.Haze = origLighting.AtmHaze
        end
    end)

    pcall(function() Library:Unload() end)
end
GENV.__ExiumAscendiaCleanup = cleanupAll

do
local MenuBox = bindText("groupbox", SettingsTab:AddRightGroupbox(tr("gbMenu"), "power"), "gbMenu")
local menuKeyLbl = bindText("label", MenuBox:AddLabel(tr("lblMenuKey")), "lblMenuKey")
menuKeyLbl:AddKeyPicker("MenuKeybind", {
    Default = "RightControl",
    NoUI = true,
    Text = "Menu Keybind",
})
Library.ToggleKeybind = Options.MenuKeybind

local lastMenuToggleAt = 0
if type(Library.Toggle) == "function" then
    local origLibToggle = Library.Toggle
    Library.Toggle = function(self, ...)
        lastMenuToggleAt = os.clock()
        return origLibToggle(self, ...)
    end
end

trackConn(UserInputService.InputBegan:Connect(function(input, gp)
    if not alive() or not gp then return end
    if UserInputService:GetFocusedTextBox() then return end
    local mk = Options.MenuKeybind
    if mk and mk._picking then return end
    local wantKey = (mk and mk.Value) or "RightControl"
    if input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode.Name == wantKey then
        task.defer(function()
            if alive() and (os.clock() - lastMenuToggleAt) > 0.08 then
                Library:Toggle()
            end
        end)
    end
end))

bindText("dropdown", MenuBox:AddDropdown("NotifySideSelect", {
    Text = tr("ddNotifySide"),
    Values = { "Right", "Left" },
    Default = "Right",
    Callback = function(side)
        if Library._notifications then
            Library._notifications:SetSide(side)
        end
    end,
}), "ddNotifySide")

bindText("button", MenuBox:AddButton({
    Text = tr("btnUnload"),
    Risky = true,
    DoubleClick = true,
    Func = cleanupAll,
}), "btnUnload")

local HudBox = bindText("groupbox", SettingsTab:AddLeftGroupbox(tr("gbHud"), "monitor"), "gbHud")
bindText("toggle", HudBox:AddToggle("HudWatermark", {
    Text = tr("togWatermark"),
    Default = true,
    Callback = function(v) Library:SetWatermarkVisibility(v) end,
}), "togWatermark")
bindText("toggle", HudBox:AddToggle("HudKeybinds", {
    Text = tr("togKeybinds"),
    Default = false,
    Callback = function(v) Library:SetKeybindListVisibility(v) end,
}), "togKeybinds")
bindText("toggle", HudBox:AddToggle("HudMobilePill", {
    Text = tr("togMobilePill"),
    Default = false,
    Callback = function(v) Library:SetMobileButtonVisibility(v) end,
}), "togMobilePill")
bindText("toggle", HudBox:AddToggle("HudQuickDock", {
    Text = tr("togQuickDock"),
    Default = true,
    Callback = function(v) Library:SetQuickDockVisibility(v) end,
}), "togQuickDock")
bindText("toggle", HudBox:AddToggle("CompactRailToggle", {
    Text = tr("togCompactRail"),
    Default = false,
    Callback = function(v) Window:SetSidebarCollapsed(v) end,
}), "togCompactRail")
end

ThemeManager:SetLibrary(Library)
SaveManager:SetLibrary(Library)
SaveManager:IgnoreThemeSettings()
SaveManager:SetIgnoreIndexes({ "MenuKeybind" })
ThemeManager:SetFolder("ExiumHub")
SaveManager:SetFolder("ExiumHub/AscendiaOnline")

ThemeManager:ApplyToTab(SettingsTab)
SaveManager:BuildConfigSection(SettingsTab)
pcall(function() SaveManager:LoadAutoloadConfig() end)
syncKillAuraRageUiLock()
applyScriptLanguage(Options.DemoLang and Options.DemoLang.Value or currentLang)

-- ============================================================================
-- HOOKS (Kill Aura HitboxController + Silent Aim GetAim + No CameraShake)
-- ============================================================================
local lockedMob, lockedRoot, lockedHum = nil, nil, nil

local function getCharacterRoot(model)
    if not model then return nil end
    return model:FindFirstChild("HumanoidRootPart")
        or model.PrimaryPart
        or model:FindFirstChild("UpperTorso")
        or model:FindFirstChild("Torso")
end

local function isTargetVulnerable(model)
    if not model or not model.Parent then return false end
    if model:GetAttribute("AegisProtected") == true then return false end
    local iframes = model:GetAttribute("IFramesUntil") or 0
    if Workspace:GetServerTimeNow() < iframes then return false end
    return true
end

local function getHurtboxDistance(model, root, originPos)
    if HurtboxMod and type(HurtboxMod.Point) == "function" then
        local ok, pt = pcall(HurtboxMod.Point, model, root, originPos)
        if ok and typeof(pt) == "Vector3" then
            return (pt - originPos).Magnitude
        end
    end
    local hb = model:FindFirstChild("Hurtbox")
    if hb and hb:IsA("BasePart") then
        local rel = hb.CFrame:PointToObjectSpace(originPos)
        local half = hb.Size * 0.5
        local clamped = hb.CFrame:PointToWorldSpace(Vector3.new(
            math.clamp(rel.X, -half.X, half.X),
            math.clamp(rel.Y, -half.Y, half.Y),
            math.clamp(rel.Z, -half.Z, half.Z)
        ))
        return (clamped - originPos).Magnitude
    end
    return (root.Position - originPos).Magnitude
end

local function collectAuraTargets(originPos, maxDist, modeOverride, frontOnly)
    local candidates = {}
    local seen = {}
    local mode = modeOverride or (Options.KillAuraMode and Options.KillAuraMode.Value) or "Mobs Only"
    local filterMap = Options.FarmTargetFilter and Options.FarmTargetFilter.Value

    local fwd = nil
    if frontOnly then
        local myChar = LocalPlayer.Character
        local myRoot = getCharacterRoot(myChar)
        local lv = (myRoot and myRoot.CFrame.LookVector) or (Workspace.CurrentCamera and Workspace.CurrentCamera.CFrame.LookVector)
        if lv then
            local flat = Vector3.new(lv.X, 0, lv.Z)
            if flat.Magnitude > 0.05 then
                fwd = flat.Unit
            end
        end
    end

    local function isInFront(targetRoot)
        if not frontOnly or not fwd then return true end
        local dXZ = Vector3.new(targetRoot.Position.X - originPos.X, 0, targetRoot.Position.Z - originPos.Z)
        if dXZ.Magnitude <= 4.5 then return true end
        return dXZ.Unit:Dot(fwd) >= 0.2
    end

    local function considerMob(m)
        if seen[m] or Players:GetPlayerFromCharacter(m) then return end
        if m:GetAttribute("Owner") ~= nil or m:GetAttribute("OwnerUserId") ~= nil then return end
        if not isTargetVulnerable(m) then return end
        local hum = m:FindFirstChildOfClass("Humanoid")
        local root = getCharacterRoot(m)
        if hum and hum.Health > 0 and root and isInFront(root) then
            local okMatch = true
            if mode == "Selected Farm Filter" then
                okMatch = matchesEntityFilter(filterMap, m, getMobBaseName(m))
            end
            if okMatch then
                local d = getHurtboxDistance(m, root, originPos)
                if d <= maxDist then
                    seen[m] = true
                    table.insert(candidates, { model = m, dist = d })
                end
            end
        end
    end

    local al = Workspace:FindFirstChild("Alive")
    if al then
        local function scanAlive(folder)
            for _, ch in ipairs(folder:GetChildren()) do
                if ch:IsA("Folder") then
                    if ch.Name ~= "Players" then
                        scanAlive(ch)
                    end
                elseif ch:IsA("Model") then
                    considerMob(ch)
                end
            end
        end
        scanAlive(al)
    end

    table.sort(candidates, function(a, b)
        return a.dist < b.dist
    end)

    local out = {}
    for i = 1, math.min(#candidates, 32) do
        out[i] = candidates[i].model
    end
    return out
end

if HitboxController and type(HitboxController.Spawn) == "function" then
    if not GENV.__ExiumAscOrigHitboxSpawn then
        GENV.__ExiumAscOrigHitboxSpawn = HitboxController.Spawn
    end
    local origSpawn = GENV.__ExiumAscOrigHitboxSpawn
    HitboxController.Spawn = function(instance, opts, ...)
        local killAuraOn = Toggles.KillAura and Toggles.KillAura.Value
        local questAuraOn = Toggles.AutoFarmQuest and Toggles.AutoFarmQuest.Value and Toggles.QuestUseAura and Toggles.QuestUseAura.Value
        if alive()
            and not questBoardTrip.active
            and instance == LocalPlayer.Character
            and (killAuraOn or questAuraOn)
        then
            local root = getCharacterRoot(instance)
            if root then
                local isSafeStyle = ((Options.KillAuraStyle and Options.KillAuraStyle.Value) or "Safe") == "Safe"
                local maxCap = isSafeStyle and 25 or 28
                local auraRange = math.clamp((Options.KillAuraRange and Options.KillAuraRange.Value) or 22, 5, maxCap)
                local modeOverride = (not killAuraOn and questAuraOn) and "Mobs Only" or nil
                local auraTargets = collectAuraTargets(root.Position, auraRange, modeOverride, isSafeStyle)
                if #auraTargets > 0 then
                    return auraTargets
                end
            end
        end
        return origSpawn(instance, opts, ...)
    end
    onCleanup(function()
        if GENV.__ExiumAscOrigHitboxSpawn and HitboxController then
            HitboxController.Spawn = GENV.__ExiumAscOrigHitboxSpawn
        end
    end)
end

local cachedWepName, cachedWepData = nil, nil
local function getEquippedWeaponInfo()
    local data = LocalPlayer:FindFirstChild("Data")
    local equip = data and data:FindFirstChild("Equipment")
    local wepVal = equip and equip:FindFirstChild("Weapon")
    local wName = wepVal and wepVal.Value
    if type(wName) ~= "string" or wName == "" then
        return nil, nil
    end
    if wName ~= cachedWepName then
        cachedWepName = wName
        if WeaponsDataMod and type(WeaponsDataMod.GetByName) == "function" then
            local ok, mod = pcall(WeaponsDataMod.GetByName, wName)
            cachedWepData = (ok and type(mod) == "table") and mod or nil
        else
            cachedWepData = nil
        end
    end
    return wName, cachedWepData
end

local function isRangedTargetVisible(origin, part, model)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local excl = {
        LocalPlayer.Character,
        Workspace:FindFirstChild("Alive"),
        Workspace:FindFirstChild("ClientVFX"),
        Workspace:FindFirstChild("GrassWake"),
        Workspace:FindFirstChild("ClientEffects"),
        Workspace:FindFirstChild("Mounts"),
    }
    if model then table.insert(excl, model) end
    params.FilterDescendantsInstances = excl
    local dir = part.Position - origin
    for _ = 1, 8 do
        local res = Workspace:Raycast(origin, dir, params)
        if not res then return true end
        if res.Instance.Transparency < 0.9 and (res.Instance.CanCollide or res.Instance.Name:sub(1, 8) == "Collide_") then
            return false
        end
        params:AddToFilter(res.Instance)
    end
    return true
end

local function resolveTargetPart(char, partChoice)
    return char:FindFirstChild(partChoice)
        or (partChoice == "UpperTorso" and char:FindFirstChild("Torso"))
        or char:FindFirstChild("Head")
        or getCharacterRoot(char)
end

local function findNearestRangedTarget(originPos, maxDist, mode, partChoice, requireVisible)
    local filterMap = Options.FarmTargetFilter and Options.FarmTargetFilter.Value
    local bestVisPart, bestVisDist = nil, maxDist
    local bestAnyPart, bestAnyDist = nil, maxDist

    local function consider(m, allowPlayer)
        if not m:IsA("Model") or not isTargetVulnerable(m) then return end
        if allowPlayer and m:GetAttribute("PvPOn") ~= true and LocalPlayer:GetAttribute("PvP") ~= true then return end
        local hum = m:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 then return end
        local part = resolveTargetPart(m, partChoice or "HumanoidRootPart")
        if not part or not part:IsA("BasePart") then return end
        local d = (part.Position - originPos).Magnitude
        if d > maxDist then return end
        if d < bestAnyDist then
            bestAnyDist = d
            bestAnyPart = part
        end
        if isRangedTargetVisible(originPos, part, m) and d < bestVisDist then
            bestVisDist = d
            bestVisPart = part
        end
    end

    if mode ~= "Players Only" then
        local al = Workspace:FindFirstChild("Alive")
        local mf = al and al:FindFirstChild("Mobs")
        if mf then
            for _, m in ipairs(mf:GetChildren()) do
                if m:IsA("Model") then
                    local okMatch = true
                    if mode == "Selected Farm Filter" then
                        okMatch = matchesEntityFilter(filterMap, m, getMobBaseName(m))
                    end
                    if okMatch then
                        consider(m, false)
                    end
                end
            end
        end
    end

    if mode == "Mobs + Players" or mode == "Players Only" then
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and plr.Character then
                consider(plr.Character, true)
            end
        end
    end

    if requireVisible then
        return bestVisPart
    end
    return bestVisPart or bestAnyPart
end

local function getSilentAimTarget()
    local cam = Workspace.CurrentCamera
    if not cam then return nil end
    local center = cam.ViewportSize * 0.5
    local useFov = Toggles.SilentUseFov and Toggles.SilentUseFov.Value
    local bestDist = useFov and ((Options.SilentFovRadius and Options.SilentFovRadius.Value) or 160) or math.huge
    local maxWDist = (Options.SilentMaxDist and Options.SilentMaxDist.Value) or 600
    local partChoice = (Options.SilentHitPart and Options.SilentHitPart.Value) or "Head"
    local mode = (Options.SilentTargets and Options.SilentTargets.Value) or "Mobs Only"
    local bestPart = nil

    local function considerModel(m)
        if not isTargetVulnerable(m) then return end
        local hum = m:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 then return end
        local part = resolveTargetPart(m, partChoice)
        if not part or not part:IsA("BasePart") then return end
        if (part.Position - cam.CFrame.Position).Magnitude > maxWDist then return end
        local vp, onScreen = cam:WorldToViewportPoint(part.Position)
        if onScreen and vp.Z > 0 then
            local sDist = (Vector2.new(vp.X, vp.Y) - center).Magnitude
            if sDist < bestDist then
                bestDist = sDist
                bestPart = part
            end
        end
    end

    if mode == "Mobs Only" or mode == "Mobs + Players" then
        local al = Workspace:FindFirstChild("Alive")
        local mf = al and al:FindFirstChild("Mobs")
        if mf then
            for _, m in ipairs(mf:GetChildren()) do
                if m:IsA("Model") then considerModel(m) end
            end
        end
    end

    if mode == "Players Only" or mode == "Mobs + Players" then
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and plr.Character then
                considerModel(plr.Character)
            end
        end
    end

    return bestPart
end

local function computePredictedAim(origin, targetPart, wInfo, ignoreGravity)
    local proj = wInfo and wInfo.Projectile
    local baseSpeed = (proj and tonumber(proj.Speed)) or 190
    local speed = math.max(baseSpeed * (1 + (LocalPlayer:GetAttribute("ProjectileSpeedBonus") or 0)), 1)
    local gravity = (not ignoreGravity and proj and tonumber(proj.Gravity)) or 0
    local targetPos = targetPart.Position
    local rootPart = (targetPart.Parent and getCharacterRoot(targetPart.Parent)) or targetPart
    local horizVel = rootPart.AssemblyLinearVelocity * Vector3.new(1, 0, 1)
    local t1 = (targetPos - origin).Magnitude / speed
    local pred = targetPos + horizVel * t1 * 0.85
    local t2 = (pred - origin).Magnitude / speed
    pred = pred + Vector3.new(0, 0.5 * gravity * t2 * t2, 0)
    local delta = pred - origin
    if delta.Magnitude > 0.01 then
        return delta.Unit, pred
    end
    return nil, nil
end

if WeaponController and type(WeaponController.GetAim) == "function" then
    if not GENV.__ExiumAscOrigGetAim then
        GENV.__ExiumAscOrigGetAim = WeaponController.GetAim
    end
    local origGetAim = GENV.__ExiumAscOrigGetAim
    WeaponController.GetAim = function(character, range, ignoreGravity, ...)
        local origin, dir, hitPos = origGetAim(character, range, ignoreGravity, ...)
        if alive()
            and not questBoardTrip.active
            and character == LocalPlayer.Character
            and typeof(origin) == "Vector3"
        then
            local partChoice = (Options.SilentHitPart and Options.SilentHitPart.Value) or "Head"
            local _, wInfo = getEquippedWeaponInfo()
            local questOn = Toggles.AutoFarmQuest and Toggles.AutoFarmQuest.Value
            local farmOn = Toggles.AutoFarm and Toggles.AutoFarm.Value
            local auraOn = Toggles.KillAura and Toggles.KillAura.Value
            local silentOn = Toggles.SilentAim and Toggles.SilentAim.Value
            local targetPart = nil

            -- 1) Active farm/quest locked target gets top priority
            if (questOn or farmOn) and lockedMob and lockedMob.Parent and lockedHum and lockedHum.Health > 0 then
                targetPart = resolveTargetPart(lockedMob, partChoice)
            end
            -- 2) Silent Aim manual cursor lock
            if not targetPart and silentOn then
                targetPart = getSilentAimTarget()
            end
            -- 3) Ranged lock for Active Farm / Kill Aura (Safe mode = front cone & <= 25 studs; Rage/Farm = full range)
            local isSafeAura = ((Options.KillAuraStyle and Options.KillAuraStyle.Value) or "Safe") == "Safe"
            if not targetPart and (auraOn or questOn or farmOn) then
                local maxR = tonumber(range) or (wInfo and wInfo.Projectile and tonumber(wInfo.Projectile.Range)) or 220
                if auraOn and isSafeAura and not (questOn or farmOn) then
                    maxR = math.min(maxR, 25)
                end
                local rMode = auraOn and (Options.KillAuraMode and Options.KillAuraMode.Value or "Mobs Only") or "Mobs Only"
                local candPart = findNearestRangedTarget(origin, maxR, rMode, partChoice, true)
                    or findNearestRangedTarget(origin, maxR, rMode, partChoice, false)
                if candPart and auraOn and isSafeAura and not (questOn or farmOn) then
                    local myRoot = getCharacterRoot(character)
                    local fwd = myRoot and Vector3.new(myRoot.CFrame.LookVector.X, 0, myRoot.CFrame.LookVector.Z)
                    local dXZ = myRoot and Vector3.new(candPart.Position.X - myRoot.Position.X, 0, candPart.Position.Z - myRoot.Position.Z)
                    if fwd and fwd.Magnitude > 0.05 and dXZ and dXZ.Magnitude > 4.5 and dXZ.Unit:Dot(fwd.Unit) < 0.2 then
                        candPart = nil
                    end
                end
                targetPart = candPart
            end

            if targetPart then
                local predDir, predPos = computePredictedAim(origin, targetPart, wInfo, ignoreGravity)
                if predDir then
                    return origin, predDir, predPos
                end
            end
        end
        return origin, dir, hitPos
    end
    onCleanup(function()
        if GENV.__ExiumAscOrigGetAim and WeaponController then
            WeaponController.GetAim = GENV.__ExiumAscOrigGetAim
        end
    end)
end

if CameraShakeMod and type(CameraShakeMod) == "table" then
    for _, fnName in ipairs({ "Jolt", "NoteHit", "FovKick" }) do
        if type(CameraShakeMod[fnName]) == "function" then
            if not GENV["__ExiumAscOrigCS_" .. fnName] then
                GENV["__ExiumAscOrigCS_" .. fnName] = CameraShakeMod[fnName]
            end
            local origFn = GENV["__ExiumAscOrigCS_" .. fnName]
            CameraShakeMod[fnName] = function(...)
                if alive() and Toggles.NoCameraShake and Toggles.NoCameraShake.Value then
                    return
                end
                return origFn(...)
            end
            onCleanup(function()
                local saved = GENV["__ExiumAscOrigCS_" .. fnName]
                if saved and CameraShakeMod then
                    CameraShakeMod[fnName] = saved
                end
            end)
        end
    end
end

trackConn(UserInputService.JumpRequest:Connect(function()
    if not alive() or not (Toggles.InfJump and Toggles.InfJump.Value) then return end
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if hum and hum.Health > 0 then
        pcall(function() hum:ChangeState(Enum.HumanoidStateType.Jumping) end)
    end
end))

trackConn(LocalPlayer.CharacterAdded:Connect(function(newChar)
    origJumpState = nil
    task.defer(function()
        if not alive() or not newChar then return end
        local hum = newChar:WaitForChild("Humanoid", 5)
        if hum then captureJumpState(hum) end
    end)
end))

-- ============================================================================
-- DRAWING POOLS (Shared Entity ESP Pool for Players + Mobs/Bosses)
-- ============================================================================
local R15_BONES = {
    { "Head", "UpperTorso" },
    { "UpperTorso", "LowerTorso" },
    { "UpperTorso", "LeftUpperArm" },
    { "LeftUpperArm", "LeftLowerArm" },
    { "LeftLowerArm", "LeftHand" },
    { "UpperTorso", "RightUpperArm" },
    { "RightUpperArm", "RightLowerArm" },
    { "RightLowerArm", "RightHand" },
    { "LowerTorso", "LeftUpperLeg" },
    { "LeftUpperLeg", "LeftLowerLeg" },
    { "LeftLowerLeg", "LeftFoot" },
    { "LowerTorso", "RightUpperLeg" },
    { "RightUpperLeg", "RightLowerLeg" },
    { "RightLowerLeg", "RightFoot" },
}

local R6_BONES = {
    { "Head", "Torso" },
    { "Torso", "Left Arm" },
    { "Torso", "Right Arm" },
    { "Torso", "Left Leg" },
    { "Torso", "Right Leg" },
}

local silentFovCircle = newDrawing("Circle")
if silentFovCircle then silentFovCircle.Thickness = 1.5; silentFovCircle.NumSides = 64; silentFovCircle.Filled = false end
local chLineH = newDrawing("Line")
local chLineV = newDrawing("Line")

local bossHudBg = newDrawing("Square")
if bossHudBg then bossHudBg.Filled = true; bossHudBg.Color = Color3.fromRGB(16, 18, 28); bossHudBg.Transparency = 0.78 end
local bossHudBorder = newDrawing("Square")
if bossHudBorder then bossHudBorder.Filled = false; bossHudBorder.Thickness = 1.2; bossHudBorder.Color = Color3.fromRGB(99, 102, 241) end
local bossHudTitle = newDrawing("Text")
if bossHudTitle then bossHudTitle.Size = 14; bossHudTitle.Center = false; bossHudTitle.Outline = true; bossHudTitle.Color = Color3.fromRGB(220, 225, 255); bossHudTitle.Text = "BOSS TIMERS" end
local bossHudLines = {}
do
    local bsRootInit = ReplicatedStorage:FindFirstChild("BossSpawns")
    local count = bsRootInit and #bsRootInit:GetChildren() or 8
    for i = 1, math.max(count, 8) do
        local ln = newDrawing("Text")
        if ln then ln.Size = 13; ln.Center = false; ln.Outline = true end
        bossHudLines[i] = ln
    end
end

local entityEspCache = {} -- keyed by Player or Mob Model
local worldEspCache = {}

local function getEntityEsp(key)
    local entry = entityEspCache[key]
    if entry then return entry end
    entry = {
        box = newDrawing("Square"),
        boxFill = newDrawing("Square"),
        corners = {},
        name = newDrawing("Text"),
        dist = newDrawing("Text"),
        tool = newDrawing("Text"),
        hpBarBg = newDrawing("Square"),
        hpBar = newDrawing("Square"),
        hpText = newDrawing("Text"),
        headDot = newDrawing("Circle"),
        tracer = newDrawing("Line"),
        bones = {},
    }
    if entry.box then entry.box.Thickness = 1.4; entry.box.Filled = false end
    if entry.boxFill then entry.boxFill.Filled = true end
    for i = 1, 8 do
        local l = newDrawing("Line")
        if l then l.Thickness = 1.6 end
        entry.corners[i] = l
    end
    for _, t in ipairs({ entry.name, entry.dist, entry.tool, entry.hpText }) do
        if t then t.Size = 13; t.Center = true; t.Outline = true end
    end
    if entry.hpBarBg then entry.hpBarBg.Filled = true; entry.hpBarBg.Color = Color3.new(0, 0, 0); entry.hpBarBg.Transparency = 0.6 end
    if entry.hpBar then entry.hpBar.Filled = true end
    if entry.headDot then entry.headDot.Filled = true; entry.headDot.Radius = 3; entry.headDot.NumSides = 16 end
    if entry.tracer then entry.tracer.Thickness = 1.2 end
    for i = 1, #R15_BONES do
        local b = newDrawing("Line")
        if b then b.Thickness = 1.3 end
        entry.bones[i] = b
    end
    entityEspCache[key] = entry
    return entry
end

local function hideEntityEsp(entry)
    if not entry then return end
    if entry.box then entry.box.Visible = false end
    if entry.boxFill then entry.boxFill.Visible = false end
    for _, l in ipairs(entry.corners) do if l then l.Visible = false end end
    if entry.name then entry.name.Visible = false end
    if entry.dist then entry.dist.Visible = false end
    if entry.tool then entry.tool.Visible = false end
    if entry.hpBarBg then entry.hpBarBg.Visible = false end
    if entry.hpBar then entry.hpBar.Visible = false end
    if entry.hpText then entry.hpText.Visible = false end
    if entry.headDot then entry.headDot.Visible = false end
    if entry.tracer then entry.tracer.Visible = false end
    for _, b in ipairs(entry.bones) do if b then b.Visible = false end end
end

local function getWorldText(key)
    local t = worldEspCache[key]
    if t then return t end
    t = newDrawing("Text")
    if t then t.Size = 13; t.Center = true; t.Outline = true end
    worldEspCache[key] = t
    return t
end

local function renderEntityEsp(key, char, hum, rootPos, head, dist, labelText, toolText, cfg, cam, vp, center)
    local entry = getEntityEsp(key)
    local headPos = (head and head:IsA("BasePart") and head.Position) or (rootPos + Vector3.new(0, 1.5, 0))
    local topPos = headPos + Vector3.new(0, 1.0, 0)
    local botPos = rootPos - Vector3.new(0, 3.0, 0)
    local midV, midOn = cam:WorldToViewportPoint(rootPos)
    local topV, topOn = cam:WorldToViewportPoint(topPos)
    local botV, botOn = cam:WorldToViewportPoint(botPos)

    local onViewport = midV.Z > 0 and (
        midOn or topOn or botOn
        or (midV.X >= -120 and midV.X <= vp.X + 120 and midV.Y >= -120 and midV.Y <= vp.Y + 120)
    )
    if not onViewport then
        hideEntityEsp(entry)
        return
    end

    local h, x, y
    if topV.Z > 0 and botV.Z > 0 then
        h = math.max(12, math.abs(botV.Y - topV.Y))
        y = math.min(topV.Y, botV.Y)
        x = topV.X - (h * 0.58) * 0.5
    else
        h = math.clamp(1850 / math.max(1, midV.Z), 12, vp.Y * 0.95)
        x = midV.X - (h * 0.58) * 0.5
        y = midV.Y - h * 0.45
    end
    local w = h * 0.58

    if entry.boxFill then
        entry.boxFill.Visible = (cfg.boxStyle ~= "Off") and cfg.boxFill
        if entry.boxFill.Visible then
            entry.boxFill.Position = Vector2.new(x, y)
            entry.boxFill.Size = Vector2.new(w, h)
            entry.boxFill.Color = cfg.boxColor
            entry.boxFill.Transparency = 1 - (cfg.boxFillAlpha / 100)
        end
    end

    if entry.box then
        entry.box.Visible = (cfg.boxStyle == "2D Box")
        if entry.box.Visible then
            entry.box.Position = Vector2.new(x, y)
            entry.box.Size = Vector2.new(w, h)
            entry.box.Color = cfg.boxColor
        end
    end

    if cfg.boxStyle == "Corner Box" then
        local cLen = math.max(4, math.min(w, h) * 0.25)
        local pts = {
            { Vector2.new(x, y), Vector2.new(x + cLen, y) },
            { Vector2.new(x, y), Vector2.new(x, y + cLen) },
            { Vector2.new(x + w, y), Vector2.new(x + w - cLen, y) },
            { Vector2.new(x + w, y), Vector2.new(x + w, y + cLen) },
            { Vector2.new(x, y + h), Vector2.new(x + cLen, y + h) },
            { Vector2.new(x, y + h), Vector2.new(x, y + h - cLen) },
            { Vector2.new(x + w, y + h), Vector2.new(x + w - cLen, y + h) },
            { Vector2.new(x + w, y + h), Vector2.new(x + w, y + h - cLen) },
        }
        for i = 1, 8 do
            local l = entry.corners[i]
            if l then
                l.Visible = true
                l.From = pts[i][1]
                l.To = pts[i][2]
                l.Color = cfg.boxColor
            end
        end
    else
        for _, l in ipairs(entry.corners) do if l then l.Visible = false end end
    end

    if entry.name then
        entry.name.Visible = cfg.showName
        if entry.name.Visible then
            entry.name.Text = labelText
            entry.name.Position = Vector2.new(x + w * 0.5, y - 16)
            entry.name.Color = cfg.nameColor
        end
    end

    if entry.dist then
        entry.dist.Visible = cfg.showDist
        if entry.dist.Visible then
            entry.dist.Text = string.format("%dm", math.floor(dist))
            entry.dist.Position = Vector2.new(x + w * 0.5, y + h + 2)
            entry.dist.Color = cfg.nameColor
        end
    end

    if entry.tool then
        entry.tool.Visible = cfg.showTool and toolText ~= nil and toolText ~= ""
        if entry.tool.Visible then
            entry.tool.Text = toolText
            entry.tool.Position = Vector2.new(x + w * 0.5, y + h + (cfg.showDist and 15 or 2))
            entry.tool.Color = cfg.boxColor
        end
    end

    local hpCur = hum and hum.Health or 100
    local hpMax = hum and math.max(1, hum.MaxHealth) or 100
    local hpPct = math.clamp(hpCur / hpMax, 0, 1)

    if entry.hpBarBg and entry.hpBar then
        entry.hpBarBg.Visible = cfg.showHp
        entry.hpBar.Visible = cfg.showHp
        if cfg.showHp then
            entry.hpBarBg.Position = Vector2.new(x - 6, y)
            entry.hpBarBg.Size = Vector2.new(3, h)
            local fillH = h * hpPct
            entry.hpBar.Position = Vector2.new(x - 5.5, y + (h - fillH))
            entry.hpBar.Size = Vector2.new(2, fillH)
            entry.hpBar.Color = Color3.fromRGB(255 * (1 - hpPct), 255 * hpPct, 60)
        end
    end

    if entry.hpText then
        entry.hpText.Visible = cfg.showHpText
        if entry.hpText.Visible then
            entry.hpText.Text = tostring(math.floor(hpCur))
            entry.hpText.Position = Vector2.new(x - 18, y)
            entry.hpText.Color = Color3.fromRGB(220, 255, 220)
        end
    end

    if entry.headDot then
        if cfg.showHeadDot and head and head:IsA("BasePart") then
            local hv, hon = cam:WorldToViewportPoint(head.Position)
            entry.headDot.Visible = hon and hv.Z > 0
            if entry.headDot.Visible then
                entry.headDot.Position = Vector2.new(hv.X, hv.Y)
                entry.headDot.Color = cfg.boxColor
            end
        else
            entry.headDot.Visible = false
        end
    end

    if entry.tracer then
        entry.tracer.Visible = cfg.showTracer
        if entry.tracer.Visible then
            local fromPt = Vector2.new(center.X, vp.Y)
            if cfg.tracerOrigin == "Center" then
                fromPt = center
            elseif cfg.tracerOrigin == "Mouse" then
                fromPt = UserInputService:GetMouseLocation()
            end
            entry.tracer.From = fromPt
            entry.tracer.To = Vector2.new(x + w * 0.5, y + h)
            entry.tracer.Color = cfg.tracerColor
        end
    end

    local pairsList = char:FindFirstChild("UpperTorso") and R15_BONES or R6_BONES
    for i = 1, #entry.bones do
        local line = entry.bones[i]
        local pair = pairsList[i]
        if line then
            if cfg.showSkeleton and pair then
                local p1 = char:FindFirstChild(pair[1])
                local p2 = char:FindFirstChild(pair[2])
                if p1 and p2 and p1:IsA("BasePart") and p2:IsA("BasePart") then
                    local v1, on1 = cam:WorldToViewportPoint(p1.Position)
                    local v2, on2 = cam:WorldToViewportPoint(p2.Position)
                    if (on1 or on2) and v1.Z > 0 and v2.Z > 0 then
                        line.Visible = true
                        line.From = Vector2.new(v1.X, v1.Y)
                        line.To = Vector2.new(v2.X, v2.Y)
                        line.Color = cfg.skeletonColor
                    else
                        line.Visible = false
                    end
                else
                    line.Visible = false
                end
            else
                line.Visible = false
            end
        end
    end
end

-- ============================================================================
-- BACKGROUND AUTOMATION LOOP (Auto M1, Skills, Farm, Chests, Drops, Anti-AFK)
-- ============================================================================
trackConn(LocalPlayer.Idled:Connect(function()
    if Toggles.AntiAFK and Toggles.AntiAFK.Value then
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
    end
end))

-- ============================================================================
-- ANTI-STAFF PROTECTION (Auto-Enabled; Joycade Studios Group + Panel Titles)
-- ============================================================================
do
local ASCENDIA_GROUP_ID = 32321488
local ASCENDIA_OWNER_ID = 511747944
local WATCHED_STAFF_IDS = {
    [11822656243] = "Staff (Yanquiert)",
    [9340922924] = "Staff (Sync_Ange)",
}
local WATCHED_STAFF_NAMES = {
    yanquiert = "Staff (Yanquiert)",
    sync_ange = "Staff (Sync_Ange)",
}
local STAFF_TITLE_SET = { Owner = true, Admin = true, Staff = true }
local antiStaffTriggered = false
local staffGroupCache = {}

local function detectStaffSync(plr)
    if not plr or plr == LocalPlayer or not plr.Parent then return nil end
    if plr.UserId == ASCENDIA_OWNER_ID then
        return "Owner (UserId)"
    end
    local watchedIdReason = WATCHED_STAFF_IDS[plr.UserId]
    if watchedIdReason then
        return watchedIdReason
    end
    local watchedNameReason = WATCHED_STAFF_NAMES[string.lower(plr.Name)]
    if watchedNameReason then
        return watchedNameReason
    end

    for _, attrName in ipairs({ "Title", "ChatTitle" }) do
        local v = plr:GetAttribute(attrName)
        if type(v) == "string" and v ~= "" then
            if STAFF_TITLE_SET[v] then
                return attrName .. ": " .. v
            end
            local low = string.lower(v)
            if low == "owner" or low == "admin" or low == "staff" or string.find(low, "moderator", 1, true) then
                return attrName .. ": " .. v
            end
        end
    end

    local dataF = plr:FindFirstChild("Data")
    local titlesF = dataF and dataF:FindFirstChild("Titles")
    if titlesF then
        local eq = titlesF:FindFirstChild("Equipped")
        if eq and eq:IsA("StringValue") and STAFF_TITLE_SET[eq.Value] then
            return "Equipped Title: " .. eq.Value
        end
        local owned = titlesF:FindFirstChild("Owned")
        if owned then
            for titleKey in pairs(STAFF_TITLE_SET) do
                if owned:FindFirstChild(titleKey) then
                    return "Panel Title: " .. titleKey
                end
            end
        end
    end

    local cached = staffGroupCache[plr.UserId]
    if cached ~= nil then
        return cached ~= false and cached or nil
    end

    local okR, rank = pcall(plr.GetRankInGroup, plr, ASCENDIA_GROUP_ID)
    if okR and type(rank) == "number" then
        if rank >= 200 then
            local okRole, role = pcall(plr.GetRoleInGroup, plr, ASCENDIA_GROUP_ID)
            local reason = string.format("Group Rank %d (%s)", rank, okRole and tostring(role) or "Staff")
            staffGroupCache[plr.UserId] = reason
            return reason
        elseif rank > 0 then
            local okRole, role = pcall(plr.GetRoleInGroup, plr, ASCENDIA_GROUP_ID)
            if okRole and type(role) == "string" then
                local low = string.lower(role)
                if string.find(low, "staff", 1, true)
                    or string.find(low, "mod", 1, true)
                    or string.find(low, "admin", 1, true)
                    or string.find(low, "owner", 1, true)
                    or string.find(low, "founder", 1, true)
                    or string.find(low, "ascendia dev", 1, true)
                then
                    local reason = string.format("Group Role: %s (%d)", role, rank)
                    staffGroupCache[plr.UserId] = reason
                    return reason
                end
            end
        end
        staffGroupCache[plr.UserId] = false
    end
    return nil
end

local function triggerAntiStaffLeave(plr, reason)
    if antiStaffTriggered or not alive() then return end
    if not (Toggles.AntiStaff and Toggles.AntiStaff.Value) then return end
    antiStaffTriggered = true

    local msg = string.format(tr("notAntiStaffLeave"), tostring(plr.DisplayName or plr.Name), tostring(plr.Name), tostring(reason))
    warn("[ExiumHub Anti-Staff]", msg)

    pcall(function()
        syncNativeAutoM1(origPlayerAttrs.AutoM1 == true)
        local ch = LocalPlayer.Character
        local h = ch and ch:FindFirstChildOfClass("Humanoid")
        if h then h:Move(Vector3.zero, false) end
    end)

    pcall(function()
        Library:Notify({
            Title = tr("notAntiStaffTitle"),
            Description = msg,
            Type = "Error",
            Time = 8,
        })
    end)

    task.spawn(function()
        task.wait(0.2)
        pcall(function()
            LocalPlayer:Kick("[ExiumHub Anti-Staff] " .. msg)
        end)
    end)
end

local function checkPlayerAntiStaff(plr)
    if not alive() or antiStaffTriggered then return end
    if not plr or plr == LocalPlayer or not plr.Parent then return end
    if not (Toggles.AntiStaff and Toggles.AntiStaff.Value) then return end
    local reason = detectStaffSync(plr)
    if reason then
        triggerAntiStaffLeave(plr, reason)
    end
end

local function watchPlayerAntiStaff(plr)
    if not plr or plr == LocalPlayer then return end
    trackConn(plr:GetAttributeChangedSignal("Title"):Connect(function()
        task.spawn(checkPlayerAntiStaff, plr)
    end))
    trackConn(plr:GetAttributeChangedSignal("ChatTitle"):Connect(function()
        task.spawn(checkPlayerAntiStaff, plr)
    end))
    task.spawn(function()
        checkPlayerAntiStaff(plr)
        if not alive() or not plr.Parent then return end
        local dataF = plr:FindFirstChild("Data") or plr:WaitForChild("Data", 15)
        local titlesF = dataF and (dataF:FindFirstChild("Titles") or dataF:WaitForChild("Titles", 10))
        if titlesF and alive() and plr.Parent then
            checkPlayerAntiStaff(plr)
            local owned = titlesF:FindFirstChild("Owned") or titlesF:WaitForChild("Owned", 8)
            if owned and alive() and plr.Parent then
                checkPlayerAntiStaff(plr)
                trackConn(owned.ChildAdded:Connect(function()
                    task.spawn(checkPlayerAntiStaff, plr)
                end))
            end
        end
    end)
end

local function scanAllPlayersAntiStaff()
    if not alive() or antiStaffTriggered then return end
    if not (Toggles.AntiStaff and Toggles.AntiStaff.Value) then return end
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            task.spawn(checkPlayerAntiStaff, plr)
        end
    end
end

GENV.__ExiumAscScanAllStaff = scanAllPlayersAntiStaff
onCleanup(function()
    if GENV.__ExiumAscScanAllStaff == scanAllPlayersAntiStaff then
        GENV.__ExiumAscScanAllStaff = nil
    end
end)

trackConn(Players.PlayerAdded:Connect(function(plr)
    watchPlayerAntiStaff(plr)
end))
for _, plr in ipairs(Players:GetPlayers()) do
    if plr ~= LocalPlayer then
        watchPlayerAntiStaff(plr)
    end
end
end

-- ============================================================================
-- BOSS & MOB ATTACK AVOIDANCE (VFX Telegraph/Projectile Tracker + AttackRings)
-- ============================================================================
local activeDrops = {}
local buildHazardSnapshot, evalHazardSnapshot, castSolidObstacleRay, findSafeFarmPosition
do
local activeHazards = {}
local MOB_ATTACK_VFX = {
    AttackRing = true, MobProjectile = true, MobTelegraph = true, DungeonBoss = true,
    FireKing = true, Glacius = true, Igris = true, Tusk = true, TuskDragons = true,
    TuskPetLasers = true, Vaelrime = true, Skaldris = true, CairnWarden = true,
    BramwellSpin = true, Floor3MobFX = true, BeholderCast = true, LazyGolem = true,
    KingCrab = true, SandFling = true, MossRoots = true, MossShaman = true,
    StagStomp = true, RimehulkSlam = true, ShardwraithRake = true, MoonfangRoar = true,
    DirewolfLeap = true, BoarRush = true, SlimeSplash = true, YetiBerg = true,
}

local function resolveModelPos(inst, offset)
    if typeof(inst) ~= "Instance" then return nil end
    if inst:IsA("Model") then
        local r = getCharacterRoot(inst)
        if r then
            return (typeof(offset) == "CFrame") and (r.CFrame * offset).Position or r.Position
        end
        local ok, piv = pcall(function()
            local pv = inst:GetPivot()
            return (typeof(offset) == "CFrame") and (pv * offset).Position or pv.Position
        end)
        return ok and piv or nil
    elseif inst:IsA("BasePart") then
        return (typeof(offset) == "CFrame") and (inst.CFrame * offset).Position or inst.Position
    end
    return nil
end

local function addCircleHazard(pos, model, radius, dur, offset, isBasic)
    if not pos and not model then return end
    table.insert(activeHazards, {
        kind = "circle",
        pos = pos,
        model = (typeof(model) == "Instance") and model or nil,
        offset = (typeof(offset) == "CFrame") and offset or nil,
        radius = math.max(tonumber(radius) or 8, 3),
        isBasic = isBasic == true,
        expiresAt = os.clock() + math.clamp(tonumber(dur) or 1.6, 0.35, 6.0),
    })
end

local function addLineHazard(fromPos, toPos, width, dur)
    if typeof(fromPos) ~= "Vector3" or typeof(toPos) ~= "Vector3" then return end
    if (toPos - fromPos).Magnitude < 0.5 then return end
    table.insert(activeHazards, {
        kind = "line",
        from = fromPos,
        to = toPos,
        halfWidth = math.max((tonumber(width) or 8) * 0.5, 3),
        expiresAt = os.clock() + math.clamp(tonumber(dur) or 1.6, 0.35, 6.0),
    })
end

local function handleVfxPacket(data)
    if type(data) ~= "table" then return end
    local req = data.Request
    if type(req) ~= "string" then return end
    if req == "HitEffectsBatch" and type(data.Effects) == "table" then
        for _, eff in ipairs(data.Effects) do handleVfxPacket(eff) end
        return
    end

    if req == "ItemDrop" then
        if data.Id ~= nil and typeof(data.Land) == "Vector3" then
            local nowClk = os.clock()
            local grace = tonumber(data.GracePeriod) or 0
            local unclaim = tonumber(data.UnclaimedTime) or 45
            activeDrops[data.Id] = {
                id = data.Id,
                pos = data.Land,
                kind = data.Kind or "Item",
                name = data.ItemId or data.SkillId or data.Kind or "Drop",
                ownerId = data.OwnerUserId,
                freeAt = nowClk + grace,
                expireAt = nowClk + grace + unclaim + 5,
                fly = data.Fly == true,
                spawnedAt = nowClk,
            }
        end
        return
    elseif req == "ItemClaim" or req == "ItemExpire" then
        if data.Id ~= nil then
            activeDrops[data.Id] = nil
        end
        return
    elseif req == "ItemDropGrace" or req == "ItemDropTimer" then
        local d = data.Id ~= nil and activeDrops[data.Id]
        if d and type(data.Remaining) == "number" then
            d.freeAt = os.clock() + data.Remaining
        end
        return
    end

    if not MOB_ATTACK_VFX[req] then return end

    -- Skip own player VFX
    local myChar = LocalPlayer.Character
    if data.SelfTest == true or data.UserId == LocalPlayer.UserId then return end
    if myChar and (data.Attacker == myChar or data.Model == myChar or data.Owner == myChar or data.Player == myChar or data.Caster == myChar) then
        return
    end

    if req == "MobProjectile" then
        local phase = data.Phase
        if phase == "Hit" or phase == "Impact" or phase == "Expire" or phase == "Remove" or phase == "Stop" or data.Parried == true then
            if data.Id ~= nil then
                for i = #activeHazards, 1, -1 do
                    if activeHazards[i].id == data.Id then table.remove(activeHazards, i) end
                end
            end
            return
        end
        local fromPos = typeof(data.From) == "Vector3" and data.From or resolveModelPos(data.Model)
        local vel = data.Velocity
        if typeof(fromPos) == "Vector3" and typeof(vel) == "Vector3" and vel.Magnitude > 1 then
            local life = math.clamp(tonumber(data.Life or data.Time) or 4.0, 0.4, 8.0)
            local rad = math.max(tonumber(data.Splash) or 0, tonumber(data.Radius) or 4, 4.5)
            table.insert(activeHazards, {
                kind = "proj",
                id = data.Id,
                from = fromPos,
                vel = vel,
                gravity = tonumber(data.Gravity) or 0,
                radius = rad,
                launchedAt = os.clock(),
                expiresAt = os.clock() + life,
            })
        end
        return
    end

    local dur = tonumber(data.Duration or data.Windup or data.Time or data.Delay or data.Hold) or 1.6

    if req == "AttackRing" then
        local bw = tonumber(data.BoxWidth)
        local bl = tonumber(data.BoxLength)
        local frame = data.Frame
        local offset = typeof(data.Offset) == "CFrame" and data.Offset or nil
        if bw and bl and bw > 0 and bl > 0 then
            local cf = (typeof(frame) == "CFrame" and frame)
                or (typeof(data.Position) == "Vector3" and CFrame.new(data.Position))
            if not cf and typeof(data.Model) == "Instance" then
                local r = data.Model:IsA("Model") and getCharacterRoot(data.Model)
                    or (data.Model:IsA("BasePart") and data.Model)
                    or nil
                if r then
                    cf = offset and (r.CFrame * offset) or r.CFrame
                end
            end
            if cf then
                addLineHazard((cf * CFrame.new(0, 0, bl * 0.5)).Position, (cf * CFrame.new(0, 0, -bl * 0.5)).Position, bw, dur)
            end
            return
        end
        local rad = tonumber(data.Radius)
        if rad and rad > 0 then
            local pos = (typeof(data.Position) == "Vector3" and data.Position)
                or (typeof(frame) == "CFrame" and frame.Position)
                or nil
            local srcModel = typeof(data.Attacker) == "Instance" and data.Attacker
                or (typeof(data.Model) == "Instance" and data.Model)
                or nil
            local isBossSrc = srcModel and srcModel:IsA("Model") and isMobBoss(srcModel, getMobBaseName(srcModel))
            local isBasic = (data.Unparryable ~= true) and (not isBossSrc) and rad <= 11
            addCircleHazard(pos, pos == nil and data.Model or nil, rad, dur, pos == nil and offset or nil, isBasic)
        end
        return
    end

    -- Generic handling for FireKing, DungeonBoss, Glacius, Vaelrime, Skaldris, Igris, Tusk, CairnWarden, BramwellSpin, etc.
    if typeof(data.From) == "Vector3" and typeof(data.To) == "Vector3" then
        addLineHazard(data.From, data.To, data.Width or data.Radius or 8, dur)
        return
    end
    for _, spotKey in ipairs({ "Spots", "Impacts", "Spots1", "Spots2" }) do
        if type(data[spotKey]) == "table" then
            local rad = tonumber(data.Radius or data.MaxRadius or data.Splash) or 10
            for _, pt in ipairs(data[spotKey]) do
                if typeof(pt) == "Vector3" then
                    addCircleHazard(pt, nil, rad, dur)
                end
            end
        end
    end
    local pos = (typeof(data.Position) == "Vector3" and data.Position)
        or (typeof(data.Target) == "Vector3" and data.Target)
        or (typeof(data.Frame) == "CFrame" and data.Frame.Position)
        or nil
    if typeof(data.Frame) == "CFrame" and tonumber(data.Width) and tonumber(data.Length) then
        local l = tonumber(data.Length)
        addLineHazard(data.Frame.Position, (data.Frame * CFrame.new(0, 0, -l)).Position, tonumber(data.Width), dur)
        return
    end
    if pos then
        local rad = tonumber(data.Radius or data.MaxRadius or data.Splash or data.Width) or 11
        addCircleHazard(pos, nil, rad, dur)
    elseif typeof(data.Model) == "Instance" then
        if req == "MobTelegraph" then return end
        local rad = tonumber(data.Radius or data.Range or data.Reach)
        if rad and rad > 0 then
            addCircleHazard(nil, data.Model, rad, dur)
        end
    end
end

GENV.__ExiumAscVfxHandler = handleVfxPacket
if NetRayMod and type(NetRayMod.GetEvent) == "function" and not GENV.__ExiumAscVfxSubscribed then
    GENV.__ExiumAscVfxSubscribed = true
    local okEv, vfxEv = pcall(NetRayMod.GetEvent, NetRayMod, "VFX")
    if okEv and vfxEv and type(vfxEv.OnEvent) == "function" then
        pcall(function()
            vfxEv:OnEvent(function(data)
                local fn = GENV.__ExiumAscVfxHandler
                if type(fn) == "function" then
                    pcall(fn, data)
                end
            end)
        end)
    end
end
onCleanup(function()
    if GENV.__ExiumAscVfxHandler == handleVfxPacket then
        GENV.__ExiumAscVfxHandler = nil
    end
end)

-- WinterKing (Krampus) custom FX danger tracker (bypasses NetRay VFX / AttackRings via WinterKingFX.Frost:note)
local wkBossFolder = ReplicatedStorage:FindFirstChild("WinterKingBoss")
local wkFxFolder = ReplicatedStorage:FindFirstChild("WinterKingFX")
local WinterKingFrostMod = wkFxFolder and safeRequire(wkFxFolder:FindFirstChild("Frost"))
if WinterKingFrostMod and type(WinterKingFrostMod.note) == "function" then
    if not GENV.__ExiumAscOrigFrostNote then
        GENV.__ExiumAscOrigFrostNote = WinterKingFrostMod.note
    end
    local origFrostNote = GENV.__ExiumAscOrigFrostNote
    WinterKingFrostMod.note = function(frostSelf, durSec, pos, rad, dirUnit, length, halfW0, halfW1, ...)
        if alive() and typeof(pos) == "Vector3" then
            local scale = (type(frostSelf) == "table" and tonumber(frostSelf.s)) or 3
            local dur = math.clamp((tonumber(durSec) or 1.6) + 0.35, 0.4, 8.0)
            if typeof(dirUnit) == "Vector3" then
                local flatDir = Vector3.new(dirUnit.X, 0, dirUnit.Z)
                if flatDir.Magnitude > 0.05 then
                    local wStart = (tonumber(halfW0) or 3) * scale + 1.0
                    local wEnd = (tonumber(halfW1 or halfW0) or 3) * scale + 1.0
                    table.insert(activeHazards, {
                        kind = "cone",
                        from = pos,
                        dir = flatDir.Unit,
                        length = (tonumber(length) or 12) * scale + 1.0,
                        w0 = wStart,
                        w1 = wEnd,
                        wkFrost = frostSelf,
                        expiresAt = os.clock() + dur,
                    })
                end
            else
                local r = math.max((tonumber(rad) or 6) * scale + 1.0, 4)
                table.insert(activeHazards, {
                    kind = "circle",
                    pos = pos,
                    radius = r,
                    isBasic = false,
                    wkFrost = frostSelf,
                    expiresAt = os.clock() + dur,
                })
            end
        end
        return origFrostNote(frostSelf, durSec, pos, rad, dirUnit, length, halfW0, halfW1, ...)
    end
    onCleanup(function()
        if GENV.__ExiumAscOrigFrostNote and WinterKingFrostMod then
            WinterKingFrostMod.note = GENV.__ExiumAscOrigFrostNote
        end
    end)

    if type(WinterKingFrostMod.clear) == "function" then
        if not GENV.__ExiumAscOrigFrostClear then
            GENV.__ExiumAscOrigFrostClear = WinterKingFrostMod.clear
        end
        local origFrostClear = GENV.__ExiumAscOrigFrostClear
        WinterKingFrostMod.clear = function(frostSelf, ...)
            for i = #activeHazards, 1, -1 do
                if activeHazards[i].wkFrost == frostSelf then
                    table.remove(activeHazards, i)
                end
            end
            return origFrostClear(frostSelf, ...)
        end
        onCleanup(function()
            if GENV.__ExiumAscOrigFrostClear and WinterKingFrostMod then
                WinterKingFrostMod.clear = GENV.__ExiumAscOrigFrostClear
            end
        end)
    end
end

local function distToSegmentXZ(px, pz, ax, az, bx, bz)
    local dx, dz = bx - ax, bz - az
    local lenSq = dx * dx + dz * dz
    if lenSq < 0.0001 then
        local ex, ez = px - ax, pz - az
        return math.sqrt(ex * ex + ez * ez)
    end
    local t = math.clamp(((px - ax) * dx + (pz - az) * dz) / lenSq, 0, 1)
    local cx, cz = ax + t * dx, az + t * dz
    local rx, rz = px - cx, pz - cz
    return math.sqrt(rx * rx + rz * rz)
end

function buildHazardSnapshot(now, margin, mobAvoidOrigin, skipNearGoalPos)
    local snap = {}
    local avoidAll = Options.FarmAvoidMode and Options.FarmAvoidMode.Value == "All Attacks (Smart Offset)"
    local wkNotFighting = wkBossFolder and wkBossFolder:GetAttribute("State") ~= "Fight"
    for i = #activeHazards, 1, -1 do
        local h = activeHazards[i]
        local wkDead = h.wkFrost and (h.wkFrost.closed or wkNotFighting)
        if now > h.expiresAt or wkDead or (h.model and not h.model.Parent) then
            table.remove(activeHazards, i)
        elseif h.isBasic and not avoidAll then
            -- Normal parryable small mob swing: stay in combat range unless All Attacks mode is selected
        elseif h.kind == "circle" then
            local c = h.pos or resolveModelPos(h.model, h.offset)
            if c then
                table.insert(snap, { kind = 1, x = c.X, z = c.Z, r = h.radius + margin, w = 2 })
            end
        elseif h.kind == "line" then
            table.insert(snap, { kind = 2, ax = h.from.X, az = h.from.Z, bx = h.to.X, bz = h.to.Z, r = h.halfWidth + margin, w = 2 })
        elseif h.kind == "cone" then
            table.insert(snap, {
                kind = 3,
                ax = h.from.X,
                az = h.from.Z,
                dx = h.dir.X,
                dz = h.dir.Z,
                len = h.length + margin,
                baseLen = math.max(h.length, 0.01),
                w0 = h.w0 + margin,
                w1 = h.w1 + margin,
                backPad = math.max(margin, 1.5),
                w = 3,
            })
        elseif h.kind == "proj" then
            local elapsed = math.max(0, now - h.launchedAt)
            local cur = h.from + h.vel * elapsed + Vector3.new(0, -0.5 * (h.gravity or 0) * elapsed * elapsed, 0)
            local futT = elapsed + 0.55
            local fut = h.from + h.vel * futT + Vector3.new(0, -0.5 * (h.gravity or 0) * futT * futT, 0)
            table.insert(snap, { kind = 2, ax = cur.X, az = cur.Z, bx = fut.X, bz = fut.Z, r = h.radius + margin, w = 4 })
        end
    end

    local rings = Workspace:FindFirstChild("AttackRings")
    if rings then
        for _, child in ipairs(rings:GetChildren()) do
            local p = child:IsA("BasePart") and child or child:FindFirstChildWhichIsA("BasePart", true)
            if p then
                local pos = p.Position
                if math.abs(p.Size.X - p.Size.Z) > 0.6 then
                    -- Rectangular box / line ring (always avoid)
                    local look = p.CFrame.LookVector
                    local flat = Vector3.new(look.X, 0, look.Z)
                    local dirUnit = (flat.Magnitude > 0.05) and flat.Unit or Vector3.new(0, 0, -1)
                    local halfLen = math.max(p.Size.Z * 0.5, 2)
                    local halfW = math.max(p.Size.X * 0.5, 2)
                    local a = pos - dirUnit * halfLen
                    local b = pos + dirUnit * halfLen
                    table.insert(snap, { kind = 2, ax = a.X, az = a.Z, bx = b.X, bz = b.Z, r = halfW + margin, w = 3 })
                else
                    -- Circular AttackRing.lua part Size = (Radius * 4, 0.05, Radius * 4)
                    local realRad = p.Size.X * 0.25
                    if avoidAll or realRad > 11 then
                        table.insert(snap, { kind = 1, x = pos.X, z = pos.Z, r = realRad + margin, w = 2 })
                    end
                end
            end
        end
    end

    local cvfx = Workspace:FindFirstChild("ClientVFX")
    if cvfx then
        for _, child in ipairs(cvfx:GetChildren()) do
            if child:IsA("BasePart") then
                local n = child.Name
                if n == "Rock" or n == "FrostRock" or n == "Sunfall" or n == "IceShard" or n == "Shaft"
                    or n == "Crescent" or n == "CrimsonCrescent" or n == "Lava" or n == "Sewage"
                    or n == "Spit" or n == "Blood" or n == "FrostironHatchet"
                then
                    local pos = child.Position
                    table.insert(snap, { kind = 1, x = pos.X, z = pos.Z, r = math.max(child.Size.X, child.Size.Z) * 0.5 + margin, w = 3 })
                end
            end
        end
    end

    -- Non-combat travel (e.g., walking to Quest Board): steer smoothly around nearby mobs
    if mobAvoidOrigin then
        local al = Workspace:FindFirstChild("Alive")
        local mf = al and al:FindFirstChild("Mobs")
        if mf then
            for _, m in ipairs(mf:GetChildren()) do
                if m:IsA("Model") then
                    local hum = m:FindFirstChildOfClass("Humanoid")
                    local mRoot = getCharacterRoot(m)
                    if hum and hum.Health > 0 and mRoot then
                        local mp = mRoot.Position
                        if (mp - mobAvoidOrigin).Magnitude <= 55 then
                            local nearGoal = skipNearGoalPos and ((mp - skipNearGoalPos).Magnitude <= 14)
                            if not nearGoal then
                                table.insert(snap, { kind = 1, x = mp.X, z = mp.Z, r = 13, w = 5 })
                            end
                        end
                    end
                end
            end
        end
    end

    return snap
end

function evalHazardSnapshot(snap, pos)
    local px, pz = pos.X, pos.Z
    local pen = 0
    for i = 1, #snap do
        local h = snap[i]
        if h.kind == 1 then
            local dx, dz = px - h.x, pz - h.z
            local dSq = dx * dx + dz * dz
            if dSq < h.r * h.r then
                pen = pen + (h.r - math.sqrt(dSq)) + h.w
            end
        elseif h.kind == 3 then
            local vx, vz = px - h.ax, pz - h.az
            local along = vx * h.dx + vz * h.dz
            if along >= -h.backPad and along <= h.len then
                local perp = math.abs(vx * h.dz - vz * h.dx)
                local hw = h.w0 + (h.w1 - h.w0) * math.clamp(along / h.baseLen, 0, 1)
                if perp < hw then
                    pen = pen + (hw - perp) + h.w
                end
            end
        else
            local d = distToSegmentXZ(px, pz, h.ax, h.az, h.bx, h.bz)
            if d < h.r then
                pen = pen + (h.r - d) + h.w
            end
        end
    end
    return pen
end

function castSolidObstacleRay(origin, deltaVec, char, extraIgnore)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.IgnoreWater = true
    local excl = {
        char,
        Workspace:FindFirstChild("Alive"),
        Workspace:FindFirstChild("ClientVFX"),
        Workspace:FindFirstChild("GrassWake"),
        Workspace:FindFirstChild("QuestChests"),
        Workspace:FindFirstChild("AttackRings"),
    }
    if extraIgnore then
        table.insert(excl, extraIgnore)
    end
    params.FilterDescendantsInstances = excl

    for _ = 1, 5 do
        local res = Workspace:Raycast(origin, deltaVec, params)
        if not res then return nil end
        local inst = res.Instance
        if inst and inst.CanCollide and inst.Transparency < 0.92 then
            return res
        end
        if inst then
            params:AddToFilter(inst)
        else
            break
        end
    end
    return nil
end

function findSafeFarmPosition(desiredPos, farmRootPos, distOffset, margin, char, targetModel, curPos, existingSnap)
    local now = os.clock()
    local snap = existingSnap or buildHazardSnapshot(now, margin)
    if #snap == 0 or evalHazardSnapshot(snap, desiredPos) <= 0 then
        return desiredPos
    end

    local yLevel = desiredPos.Y
    local refPos = curPos or desiredPos
    local bestPos = desiredPos
    local bestPen = evalHazardSnapshot(snap, desiredPos)
    local bestClearPos, bestClearDist = nil, math.huge
    local bestUnblockedAny, bestUnblockedDist = nil, math.huge

    local function testCandidate(cand)
        local pen = evalHazardSnapshot(snap, cand)
        local blocked = false
        if char then
            local rayOrig = refPos + Vector3.new(0, 0.8, 0)
            local rayDelta = Vector3.new(cand.X - refPos.X, 0, cand.Z - refPos.Z)
            if rayDelta.Magnitude > 1 then
                blocked = castSolidObstacleRay(rayOrig, rayDelta, char, targetModel) ~= nil
            end
        end
        local dd = Vector3.new(cand.X - refPos.X, 0, cand.Z - refPos.Z).Magnitude
        if pen <= 0 then
            if not blocked and dd < bestClearDist then
                bestClearDist = dd
                bestClearPos = cand
            elseif dd < bestUnblockedDist then
                bestUnblockedDist = dd
                bestUnblockedAny = cand
            end
        else
            local weightedPen = pen + (blocked and 8 or 0)
            if weightedPen < bestPen then
                bestPen = weightedPen
                bestPos = cand
            end
        end
    end

    -- 1) Fast local sidestep around current player position (stays within melee range for small swings)
    local maxSidestepRange = math.max(distOffset + 10, 18)
    for _, stepRad in ipairs({ 6, 8.5, 11.5 }) do
        for step = 0, 15 do
            local ang = (step / 16) * math.pi * 2
            local cand = Vector3.new(refPos.X + math.cos(ang) * stepRad, yLevel, refPos.Z + math.sin(ang) * stepRad)
            if Vector3.new(cand.X - farmRootPos.X, 0, cand.Z - farmRootPos.Z).Magnitude <= maxSidestepRange then
                testCandidate(cand)
            end
        end
    end
    if bestClearPos then
        return bestClearPos
    end

    -- 2) Expanding rings around target mob/boss (covers large world-boss AoEs up to 100+ studs)
    local ringRadii = {
        math.min(distOffset, 7.5), distOffset, distOffset + 3, distOffset + 6,
        distOffset + 10, distOffset + 15, distOffset + 22, distOffset + 32,
        distOffset + 45, distOffset + 60, distOffset + 78, distOffset + 96,
    }
    for _, rad in ipairs(ringRadii) do
        for step = 0, 15 do
            local ang = (step / 16) * math.pi * 2
            local cand = Vector3.new(farmRootPos.X + math.cos(ang) * rad, yLevel, farmRootPos.Z + math.sin(ang) * rad)
            testCandidate(cand)
        end
        if bestClearPos then
            return bestClearPos
        end
    end

    return bestUnblockedAny or bestPos
end
end

local lastTargetScanAt = 0
local finishQuestBoardTrip = nil
local lootWalkGoal = nil
do
local lastSkillAt = 0
local lastEquipTryAt = 0
local orbitAngle = 0
local questWalkGoal = nil
local questWalkTolerance = 8

local walkState = {
    waypoints = nil,
    wpIndex = 1,
    lastPathAt = 0,
    lastPathGoal = nil,
    computing = false,
    lastProgressAt = os.clock(),
    lastProgressPos = nil,
    unstuckUntil = 0,
    unstuckDir = nil,
    lastJumpAt = 0,
    steerSide = 1,
    moveDir = nil,
    wasMoving = false,
    faceRoot = nil,
}

local wePausedAutoRotate = false
local function restoreAutoRotate(hum)
    if wePausedAutoRotate then
        wePausedAutoRotate = false
        if hum and hum.Parent then
            pcall(function()
                hum.AutoRotate = (LocalPlayer:GetAttribute("ShiftLocked") ~= true)
            end)
        end
    end
end

pcall(function() RunService:UnbindFromRenderStep("_ExiumAscWalk") end)
RunService:BindToRenderStep("_ExiumAscWalk", Enum.RenderPriority.Character.Value + 1, function()
    if not alive() then return end
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local hrp = getCharacterRoot(char)
    if not char or not hum or hum.Health <= 0 then
        restoreAutoRotate(hum)
        return
    end

    if walkState.moveDir then
        hum:Move(walkState.moveDir, false)
    end

    local fRoot = walkState.faceRoot
    if fRoot and fRoot.Parent and hrp
        and char:GetAttribute("Mounted") ~= true
        and char:GetAttribute("WingFlying") == nil
        and LocalPlayer:GetAttribute("ShiftLocked") ~= true
        and not hum.PlatformStand
        and char:GetAttribute("Ragdolled") ~= true
        and char:GetAttribute("Gripped") ~= true
    then
        hum.AutoRotate = false
        wePausedAutoRotate = true
        local lookAtPos = Vector3.new(fRoot.Position.X, hrp.Position.Y, fRoot.Position.Z)
        if (lookAtPos - hrp.Position).Magnitude > 0.2 then
            hrp.CFrame = CFrame.lookAt(hrp.Position, lookAtPos)
        end
    else
        restoreAutoRotate(hum)
    end
end)
onCleanup(function()
    walkState.moveDir = nil
    walkState.faceRoot = nil
    local ch = LocalPlayer.Character
    restoreAutoRotate(ch and ch:FindFirstChildOfClass("Humanoid"))
    pcall(function() RunService:UnbindFromRenderStep("_ExiumAscWalk") end)
end)

local function stopWalkMove(hum)
    walkState.moveDir = nil
    if walkState.wasMoving and hum then
        pcall(function() hum:Move(Vector3.zero, false) end)
        walkState.wasMoving = false
    end
end

local function clearWalkNavigation(hum)
    walkState.waypoints = nil
    walkState.wpIndex = 1
    walkState.lastPathGoal = nil
    walkState.unstuckUntil = 0
    walkState.unstuckDir = nil
    walkState.lastProgressPos = nil
    stopWalkMove(hum)
end

local function requestWalkPath(startPos, goalPos)
    local now = os.clock()
    if walkState.computing or (now - walkState.lastPathAt) < 0.65 then
        return
    end
    walkState.computing = true
    walkState.lastPathAt = now
    walkState.lastPathGoal = goalPos

    task.spawn(function()
        local path = PathfindingService:CreatePath({
            AgentRadius = 2.6,
            AgentHeight = 5.5,
            AgentCanJump = true,
            AgentCanClimb = false,
            WaypointSpacing = 6,
        })
        local ok = pcall(function()
            path:ComputeAsync(startPos, goalPos)
        end)
        if alive() and ok and path.Status == Enum.PathStatus.Success then
            local wps = path:GetWaypoints()
            if #wps >= 2 then
                walkState.waypoints = wps
                walkState.wpIndex = 2
            else
                walkState.waypoints = nil
                walkState.wpIndex = 1
            end
        else
            walkState.waypoints = nil
            walkState.wpIndex = 1
        end
        walkState.computing = false
    end)
end

local function rotateDirY(dirUnit, deg)
    local rad = math.rad(deg)
    local c, s = math.cos(rad), math.sin(rad)
    return Vector3.new(dirUnit.X * c - dirUnit.Z * s, 0, dirUnit.X * s + dirUnit.Z * c).Unit
end

local function stepWalkToward(char, hrp, hum, goalPos, targetModel, hazardSnap)
    local now = os.clock()
    local pos = hrp.Position
    local toGoalXZ = Vector3.new(goalPos.X - pos.X, 0, goalPos.Z - pos.Z)
    local goalDistXZ = toGoalXZ.Magnitude
    if goalDistXZ <= 1.2 then
        stopWalkMove(hum)
        return
    end

    -- Progress / stuck detection (recomputes path + triggers smart lateral unstuck slide)
    if not walkState.lastProgressPos or not walkState.wasMoving then
        walkState.lastProgressPos = pos
        walkState.lastProgressAt = now
    elseif (now - walkState.lastProgressAt) >= 0.65 then
        local movedXZ = Vector3.new(pos.X - walkState.lastProgressPos.X, 0, pos.Z - walkState.lastProgressPos.Z).Magnitude
        walkState.lastProgressPos = pos
        walkState.lastProgressAt = now
        if movedXZ < 1.1 then
            walkState.waypoints = nil
            walkState.lastPathAt = 0
            local goalDir = toGoalXZ.Unit
            local leftDir = rotateDirY(goalDir, -85)
            local rightDir = rotateDirY(goalDir, 85)
            local chestOrigin = pos + Vector3.new(0, 0.8, 0)
            local hitL = castSolidObstacleRay(chestOrigin, leftDir * 9, char, targetModel)
            local hitR = castSolidObstacleRay(chestOrigin, rightDir * 9, char, targetModel)
            local distL = hitL and (hitL.Position - chestOrigin).Magnitude or 9
            local distR = hitR and (hitR.Position - chestOrigin).Magnitude or 9
            if math.abs(distL - distR) < 0.8 then
                walkState.steerSide = -walkState.steerSide
                walkState.unstuckDir = (walkState.steerSide > 0) and rightDir or leftDir
            else
                walkState.unstuckDir = (distR > distL) and rightDir or leftDir
                walkState.steerSide = (distR > distL) and 1 or -1
            end
            walkState.unstuckUntil = now + 0.45
            if (now - walkState.lastJumpAt) >= 0.55 then
                hum.Jump = true
                walkState.lastJumpAt = now
            end
        end
    end

    if now < walkState.unstuckUntil and walkState.unstuckDir then
        walkState.moveDir = walkState.unstuckDir
        walkState.wasMoving = true
        return
    end

    -- Check direct sight vs obstacle/long-distance pathfinding
    local chestOrigin = pos + Vector3.new(0, 0.8, 0)
    local directCheckDist = math.min(goalDistXZ, 18)
    local directBlocked = castSolidObstacleRay(chestOrigin, toGoalXZ.Unit * directCheckDist, char, targetModel) ~= nil
    local inLocalEscape = false
    if hazardSnap and #hazardSnap > 0 and goalDistXZ <= 115 then
        inLocalEscape = evalHazardSnapshot(hazardSnap, pos) > 0
    end

    local steerTarget = goalPos
    if (goalDistXZ > 24 or directBlocked) and not inLocalEscape then
        local needNewPath = (not walkState.waypoints)
            or (walkState.wpIndex > #walkState.waypoints)
            or (not walkState.lastPathGoal)
            or ((goalPos - walkState.lastPathGoal).Magnitude > 10)
        if needNewPath then
            requestWalkPath(pos, goalPos)
        end

        if walkState.waypoints then
            while walkState.wpIndex <= #walkState.waypoints do
                local wp = walkState.waypoints[walkState.wpIndex]
                local wpDist = Vector3.new(wp.Position.X - pos.X, 0, wp.Position.Z - pos.Z).Magnitude
                if wpDist <= 4.5 then
                    if wp.Action == Enum.PathWaypointAction.Jump and (now - walkState.lastJumpAt) >= 0.55 then
                        hum.Jump = true
                        walkState.lastJumpAt = now
                    end
                    walkState.wpIndex = walkState.wpIndex + 1
                else
                    break
                end
            end
            if walkState.wpIndex <= #walkState.waypoints then
                local wp = walkState.waypoints[walkState.wpIndex]
                steerTarget = wp.Position
                local wpDist = Vector3.new(wp.Position.X - pos.X, 0, wp.Position.Z - pos.Z).Magnitude
                if wp.Action == Enum.PathWaypointAction.Jump and wpDist <= 7.5 and (now - walkState.lastJumpAt) >= 0.55 then
                    hum.Jump = true
                    walkState.lastJumpAt = now
                end
            end
        end
    else
        walkState.waypoints = nil
        walkState.wpIndex = 1
    end

    local rawDir = Vector3.new(steerTarget.X - pos.X, 0, steerTarget.Z - pos.Z)
    if rawDir.Magnitude < 0.05 then
        stopWalkMove(hum)
        return
    end
    local finalDir = rawDir.Unit

    -- Step-up jump probe (jumps only over steep steps/rocks/logs, not walkable slopes)
    local lowHit = castSolidObstacleRay(pos - Vector3.new(0, 1.6, 0), finalDir * 5.2, char, targetModel)
    local headHit = castSolidObstacleRay(pos + Vector3.new(0, 2.3, 0), finalDir * 6.0, char, targetModel)
    if lowHit and lowHit.Normal.Y < 0.6 and not headHit and (now - walkState.lastJumpAt) >= 0.55 then
        hum.Jump = true
        walkState.lastJumpAt = now
    end

    -- Real-time whisker steering around trees / walls / incoming attacks / avoided mobs
    local frontHit = castSolidObstacleRay(chestOrigin, finalDir * 8.5, char, targetModel)
    local hazAheadPen = 0
    if hazardSnap and #hazardSnap > 0 then
        hazAheadPen = math.max(
            evalHazardSnapshot(hazardSnap, pos + finalDir * 7),
            evalHazardSnapshot(hazardSnap, pos + finalDir * 3.5)
        )
    end
    if frontHit or hazAheadPen > 0 then
        local s = walkState.steerSide
        local angles = { 28 * s, -28 * s, 54 * s, -54 * s, 80 * s, -80 * s, 108 * s, -108 * s, 138 * s, -138 * s }
        local bestDir = nil
        local bestHazPen = frontHit and math.huge or hazAheadPen
        for _, ang in ipairs(angles) do
            local candDir = rotateDirY(finalDir, ang)
            if not castSolidObstacleRay(chestOrigin, candDir * 10.5, char, targetModel) then
                local hPen = 0
                if hazardSnap and #hazardSnap > 0 then
                    hPen = math.max(
                        evalHazardSnapshot(hazardSnap, pos + candDir * 7),
                        evalHazardSnapshot(hazardSnap, pos + candDir * 3.5)
                    )
                end
                if hPen <= 0 then
                    bestDir = candDir
                    walkState.steerSide = (ang >= 0) and 1 or -1
                    break
                elseif hPen < bestHazPen then
                    bestHazPen = hPen
                    bestDir = candDir
                end
            end
        end
        if bestDir then
            finalDir = bestDir
        end
    end

    walkState.moveDir = finalDir
    walkState.wasMoving = true
end

local function findNearestFarmMob(originPos)
    local al = Workspace:FindFirstChild("Alive")
    local mf = al and al:FindFirstChild("Mobs")
    if not mf then return nil, nil end
    local maxD = (Options.FarmMaxRange and Options.FarmMaxRange.Value) or 1500
    local filterMap = Options.FarmTargetFilter and Options.FarmTargetFilter.Value
    local bestMob, bestRoot, bestD = nil, nil, maxD
    for _, m in ipairs(mf:GetChildren()) do
        if m:IsA("Model") then
            local hum = m:FindFirstChildOfClass("Humanoid")
            local root = getCharacterRoot(m)
            if hum and hum.Health > 0 and root and matchesEntityFilter(filterMap, m, getMobBaseName(m)) then
                local d = (root.Position - originPos).Magnitude
                if d < bestD then
                    bestD = d
                    bestMob = m
                    bestRoot = root
                end
            end
        end
    end
    return bestMob, bestRoot
end

local questBossWaitPos = nil
local currentQuestSummary = "Idle"

local function findNearestMobByType(mobType, originPos)
    local al = Workspace:FindFirstChild("Alive")
    local mf = al and al:FindFirstChild("Mobs")
    if not mf then return nil, nil, math.huge end
    local bestMob, bestRoot, bestD = nil, nil, math.huge
    for _, m in ipairs(mf:GetChildren()) do
        if m:IsA("Model") and getMobBaseName(m) == mobType then
            local hum = m:FindFirstChildOfClass("Humanoid")
            local root = getCharacterRoot(m)
            if hum and hum.Health > 0 and root then
                local d = (root.Position - originPos).Magnitude
                if d < bestD then
                    bestD = d
                    bestMob = m
                    bestRoot = root
                end
            end
        end
    end
    return bestMob, bestRoot, bestD
end

local function findBossSpawnPosForMob(mobType)
    local bs = ReplicatedStorage:FindFirstChild("BossSpawns")
    if not bs then return nil end
    for _, cfg in ipairs(bs:GetChildren()) do
        if cfg:GetAttribute("MobType") == mobType then
            local pos = cfg:GetAttribute("Position") or cfg:GetAttribute("SpawnPosition") or cfg:GetAttribute("Center")
            if typeof(pos) == "Vector3" then
                return pos
            end
        end
    end
    return nil
end

local function findNearestQuestAreaPos(mobType, originPos)
    local qa = ReplicatedStorage:FindFirstChild("QuestAreas")
    local folder = qa and mobType and qa:FindFirstChild(mobType)
    if not folder then return nil end
    local bestPos, bestD = nil, math.huge
    for _, v in ipairs(folder:GetChildren()) do
        if v:IsA("Vector3Value") then
            local p = v.Value
            local d = originPos and (Vector3.new(p.X - originPos.X, 0, p.Z - originPos.Z).Magnitude) or 0
            if d < bestD then
                bestD = d
                bestPos = p
            end
        end
    end
    return bestPos
end

local function selectBestActiveQuestTarget(originPos)
    local data = LocalPlayer:FindFirstChild("Data")
    local qData = data and data:FindFirstChild("Quests")
    local activeF = qData and qData:FindFirstChild("Active")
    if not activeF or not QuestsDataMod or type(QuestsDataMod.Definitions) ~= "table" then
        return nil, nil, nil, nil
    end

    local defs = QuestsDataMod.Definitions
    local bestChoice = nil
    local bestScore = math.huge
    local fallbackChoice = nil

    for _, ch in ipairs(activeF:GetChildren()) do
        local qId = ch.Name
        local def = defs[qId]
        if type(def) == "table" and type(def.Objective) == "table" then
            local obj = def.Objective
            local progress = (ch:IsA("ValueBase") and tonumber(ch.Value)) or 0
            local need = tonumber(obj.Count) or 1
            if progress < need then
                local kind = obj.Kind or "Defeat"
                if kind == "Visit" and typeof(obj.Spot) == "Vector3" then
                    return { kind = "Visit", id = qId, name = def.Name or qId, spot = obj.Spot, progress = progress, need = need }, nil, nil, "Visit: " .. tostring(obj.Label or def.Name or qId)
                elseif kind == "Defeat" and type(obj.Mob) == "string" then
                    local mob, root, dist = findNearestMobByType(obj.Mob, originPos)
                    local rem = need - progress
                    if mob and root then
                        -- Lower score = higher priority: prioritize nearly finished & closest spawned mobs
                        local finishBonus = (rem <= 3) and -400 or 0
                        local bossPenalty = BOSS_SET[obj.Mob] and 350 or 0
                        local score = dist + rem * 18 + finishBonus + bossPenalty
                        if score < bestScore then
                            bestScore = score
                            bestChoice = { kind = "Defeat", id = qId, mobType = obj.Mob, mob = mob, root = root, progress = progress, need = need }
                        end
                    elseif not fallbackChoice then
                        local bsPos = findBossSpawnPosForMob(obj.Mob) or findNearestQuestAreaPos(obj.Mob, originPos)
                        fallbackChoice = { kind = "WaitMob", id = qId, mobType = obj.Mob, waitPos = bsPos, progress = progress, need = need }
                    end
                end
            end
        end
    end

    if bestChoice then
        return bestChoice, bestChoice.mob, bestChoice.root, string.format("%s (%d/%d)", tostring(bestChoice.mobType), bestChoice.progress, bestChoice.need)
    end
    if fallbackChoice then
        return fallbackChoice, nil, nil, string.format("Waiting: %s (%d/%d)", tostring(fallbackChoice.mobType), fallbackChoice.progress, fallbackChoice.need)
    end
    return nil, nil, nil, "Idle"
end

local lockedMobMode = nil -- "quest" or "farm"
local lockedQuestId, lockedQuestMobType = nil, nil
lastTargetScanAt = 0

local function isLockedTargetValid(questAutoActive, normalFarmActive)
    if not lockedMob or not lockedMob.Parent or not lockedRoot or not lockedRoot.Parent or not lockedHum or lockedHum.Health <= 0 then
        return false
    end
    if questAutoActive and lockedMobMode == "quest" and lockedQuestId then
        local data = LocalPlayer:FindFirstChild("Data")
        local qData = data and data:FindFirstChild("Quests")
        local activeF = qData and qData:FindFirstChild("Active")
        local qChild = activeF and activeF:FindFirstChild(lockedQuestId)
        if not qChild then return false end
        local def = QuestsDataMod and QuestsDataMod.Definitions and QuestsDataMod.Definitions[lockedQuestId]
        local need = (def and def.Objective and tonumber(def.Objective.Count)) or 1
        local prog = (qChild:IsA("ValueBase") and tonumber(qChild.Value)) or 0
        if prog >= need then return false end
        return true
    elseif normalFarmActive and lockedMobMode == "farm" then
        local filterMap = Options.FarmTargetFilter and Options.FarmTargetFilter.Value
        return matchesEntityFilter(filterMap, lockedMob, getMobBaseName(lockedMob))
    end
    return false
end

-- No Slowdown (clears HitSlowUntil, BowSlowUntil, SkillSlowUntil)
local function enforceNoSlowdown()
    if not (Toggles.NoSlowdown and Toggles.NoSlowdown.Value) then return end

    if (LocalPlayer:GetAttribute("HitSlowUntil") or 0) > 0 then
        LocalPlayer:SetAttribute("HitSlowUntil", 0)
        LocalPlayer:SetAttribute("HitSlowAmount", 0)
    end
    if (LocalPlayer:GetAttribute("BowSlowUntil") or 0) > 0 then
        LocalPlayer:SetAttribute("BowSlowUntil", 0)
    end

    local ch = LocalPlayer.Character
    if ch and (ch:GetAttribute("SkillSlowUntil") or 0) > 0 then
        ch:SetAttribute("SkillSlowUntil", 0)
        ch:SetAttribute("SkillSlow", 0)
    end
end

for _, attrName in ipairs({ "HitSlowUntil", "BowSlowUntil" }) do
    trackConn(LocalPlayer:GetAttributeChangedSignal(attrName):Connect(function()
        if alive() and Toggles.NoSlowdown and Toggles.NoSlowdown.Value then
            if (LocalPlayer:GetAttribute(attrName) or 0) > 0 then
                LocalPlayer:SetAttribute(attrName, 0)
                if attrName == "HitSlowUntil" then
                    LocalPlayer:SetAttribute("HitSlowAmount", 0)
                end
            end
        end
    end))
end

local function bindCharNoSlow(ch)
    if not ch then return end
    trackConn(ch:GetAttributeChangedSignal("SkillSlowUntil"):Connect(function()
        if alive() and Toggles.NoSlowdown and Toggles.NoSlowdown.Value then
            if (ch:GetAttribute("SkillSlowUntil") or 0) > 0 then
                ch:SetAttribute("SkillSlowUntil", 0)
                ch:SetAttribute("SkillSlow", 0)
            end
        end
    end))
end
bindCharNoSlow(LocalPlayer.Character)
trackConn(LocalPlayer.CharacterAdded:Connect(bindCharNoSlow))

-- Walk-based smooth combat, obstacle steering, chests/loot & attack evasion (no CFrame teleporting)
finishQuestBoardTrip = nil
lootWalkGoal = nil
local chestAttemptAt = {}
local dropAttemptUntil = {}

local function getChestIdAndPos(c)
    if not c or not c.Parent then return nil, nil end
    local cid = c:GetAttribute("ChestId") or c.Name
    local okP, piv = pcall(function() return c:GetPivot().Position end)
    return cid, okP and piv or nil
end

local function isOwnUnopenedChest(c)
    if not c or not c.Parent then return false end
    if c:GetAttribute("OwnerUserId") ~= LocalPlayer.UserId then return false end
    if c:GetAttribute("OpenedAt") ~= nil or c:GetAttribute("Gone") == true then return false end
    local spawnedAt = c:GetAttribute("SpawnedAt")
    if type(spawnedAt) == "number" and (Workspace:GetServerTimeNow() - spawnedAt) < 1.2 then
        return false
    end
    return true
end

local function tryOpenChestImmediate(c, now)
    local cid = c and (c:GetAttribute("ChestId") or c.Name)
    if not cid or (now - (chestAttemptAt[cid] or 0)) < 1.2 then return end
    chestAttemptAt[cid] = now
    task.spawn(function()
        netRequest("QuestChest", { Id = cid })
    end)
end

local function tryOpenNearbyOwnChests(originPos, now)
    local qc = Workspace:FindFirstChild("QuestChests")
    if not qc then return end
    for _, c in ipairs(qc:GetChildren()) do
        if isOwnUnopenedChest(c) then
            local _, pos = getChestIdAndPos(c)
            if pos and (pos - originPos).Magnitude <= 11.2 then
                tryOpenChestImmediate(c, now)
            end
        end
    end
end

local function hasSelectedEnemyWithin(originPos, radius, questAutoActive, normalFarmActive)
    if not radius or radius <= 0 then return false end
    if not questAutoActive and not normalFarmActive then return false end
    local al = Workspace:FindFirstChild("Alive")
    local mf = al and al:FindFirstChild("Mobs")
    if not mf then return false end

    local questMobSet = nil
    if questAutoActive then
        questMobSet = {}
        local data = LocalPlayer:FindFirstChild("Data")
        local qData = data and data:FindFirstChild("Quests")
        local activeF = qData and qData:FindFirstChild("Active")
        local defs = QuestsDataMod and QuestsDataMod.Definitions or {}
        if activeF then
            for _, ch in ipairs(activeF:GetChildren()) do
                local def = defs[ch.Name]
                local obj = def and def.Objective
                if type(obj) == "table" and obj.Kind == "Defeat" and type(obj.Mob) == "string" then
                    local prog = (ch:IsA("ValueBase") and tonumber(ch.Value)) or 0
                    local need = tonumber(obj.Count) or 1
                    if prog < need then
                        questMobSet[obj.Mob] = true
                    end
                end
            end
        end
    end

    local filterMap = Options.FarmTargetFilter and Options.FarmTargetFilter.Value
    for _, m in ipairs(mf:GetChildren()) do
        if m:IsA("Model") then
            local hum = m:FindFirstChildOfClass("Humanoid")
            local root = getCharacterRoot(m)
            if hum and hum.Health > 0 and root then
                if (root.Position - originPos).Magnitude <= radius then
                    local baseName = getMobBaseName(m)
                    if questMobSet then
                        if questMobSet[baseName] then return true end
                    elseif normalFarmActive then
                        if matchesEntityFilter(filterMap, m, baseName) then return true end
                    end
                end
            end
        end
    end
    return false
end

local function findNearestLootTarget(originPos, maxDist, now)
    if Toggles.AutoOpenChests and Toggles.AutoOpenChests.Value then
        local qc = Workspace:FindFirstChild("QuestChests")
        if qc then
            local bestChest, bestCid, bestPos, bestD = nil, nil, nil, maxDist
            for _, c in ipairs(qc:GetChildren()) do
                if isOwnUnopenedChest(c) then
                    local cid, pos = getChestIdAndPos(c)
                    if cid and pos then
                        local d = (pos - originPos).Magnitude
                        if d < bestD then
                            bestD = d
                            bestChest = c
                            bestCid = cid
                            bestPos = pos
                        end
                    end
                end
            end
            if bestChest then
                return { kind = "chest", obj = bestChest, id = bestCid, pos = bestPos }
            end
        end
    end

    if Toggles.AutoCollectDrops and Toggles.AutoCollectDrops.Value then
        local bestDrop, bestD = nil, maxDist
        for id, d in pairs(activeDrops) do
            if now > d.expireAt then
                activeDrops[id] = nil
            elseif (not d.fly)
                and now >= (d.spawnedAt + 0.65)
                and (d.ownerId == nil or d.ownerId == LocalPlayer.UserId or now >= d.freeAt)
                and (dropAttemptUntil[id] or 0) <= now
            then
                local dist = (d.pos - originPos).Magnitude
                if dist < bestD then
                    bestD = dist
                    bestDrop = { kind = "drop", id = id, pos = d.pos, arrivedAt = nil }
                end
            end
        end
        if bestDrop then
            return bestDrop
        end
    end
    return nil
end

local function findFaceTargetRoot(originPos, maxDist)
    if lockedMob and lockedMob.Parent and lockedRoot and lockedRoot.Parent and lockedHum and lockedHum.Health > 0 then
        if (lockedRoot.Position - originPos).Magnitude <= maxDist then
            return lockedRoot
        end
    end
    local al = Workspace:FindFirstChild("Alive")
    local mf = al and al:FindFirstChild("Mobs")
    if not mf then return nil end

    local killAuraOn = Toggles.KillAura and Toggles.KillAura.Value
    local mode = killAuraOn and (Options.KillAuraMode and Options.KillAuraMode.Value) or "Mobs Only"
    local filterMap = Options.FarmTargetFilter and Options.FarmTargetFilter.Value

    local bestRoot, bestD = nil, maxDist
    for _, m in ipairs(mf:GetChildren()) do
        if m:IsA("Model") and isTargetVulnerable(m) then
            local hum = m:FindFirstChildOfClass("Humanoid")
            local root = getCharacterRoot(m)
            if hum and hum.Health > 0 and root then
                local okMatch = true
                if mode == "Selected Farm Filter" then
                    okMatch = matchesEntityFilter(filterMap, m, getMobBaseName(m))
                end
                if okMatch then
                    local d = getHurtboxDistance(m, root, originPos)
                    if d <= bestD then
                        bestD = d
                        bestRoot = root
                    end
                end
            end
        end
    end
    return bestRoot
end

trackConn(RunService.Heartbeat:Connect(function(dt)
    if not alive() then return end
    enforceNoSlowdown()
    local char = LocalPlayer.Character
    local hrp = getCharacterRoot(char)
    local hum = char and char:FindFirstChildOfClass("Humanoid")

    if questTeleportBusy then
        walkState.faceRoot = nil
        stopWalkMove(hum)
        return
    end

    -- Walk-based Quest Board travel (avoids attacks & mobs, zero combat)
    if questBoardTrip.active then
        walkState.faceRoot = nil
        if (not questBoardTrip.manualNotify) and not (Toggles.AutoQuestTake and Toggles.AutoQuestTake.Value) then
            questBoardTrip.active = false
            questBoardTrip.takingNow = false
            clearWalkNavigation(hum)
            return
        end
        if not char or not hrp or not hum or hum.Health <= 0 then
            clearWalkNavigation(hum)
            return
        end
        local bPos = questBoardTrip.boardPos
        if not bPos then
            questBoardTrip.active = false
            clearWalkNavigation(hum)
            return
        end
        if (os.clock() - questBoardTrip.startedAt) > 95 and not questBoardTrip.takingNow then
            questBoardTrip.active = false
            clearWalkNavigation(hum)
            return
        end

        local distXZ = Vector3.new(bPos.X - hrp.Position.X, 0, bPos.Z - hrp.Position.Z).Magnitude
        if questBoardTrip.takingNow or distXZ <= 20 then
            stopWalkMove(hum)
            if not questBoardTrip.takingNow and type(finishQuestBoardTrip) == "function" then
                questBoardTrip.takingNow = true
                task.spawn(finishQuestBoardTrip)
            end
            return
        end

        local margin = (Options.FarmAvoidMargin and Options.FarmAvoidMargin.Value) or 3
        local travelSnap = buildHazardSnapshot(os.clock(), margin, hrp.Position, bPos)
        stepWalkToward(char, hrp, hum, bPos, nil, travelSnap)
        return
    end

    local lootAutoActive = (Toggles.AutoOpenChests and Toggles.AutoOpenChests.Value) or (Toggles.AutoCollectDrops and Toggles.AutoCollectDrops.Value)
    local questAutoActive = Toggles.AutoFarmQuest and Toggles.AutoFarmQuest.Value
    local normalFarmActive = Toggles.AutoFarm and Toggles.AutoFarm.Value
    local rageAuraOn = isRageKillAuraActive()
    local safeAuraOn = (Toggles.KillAura and Toggles.KillAura.Value) and not rageAuraOn
    local autoM1On = (Toggles.AutoM1 and Toggles.AutoM1.Value) and not rageAuraOn

    if not char or not hrp or not hum or hum.Health <= 0 then
        walkState.faceRoot = nil
        clearWalkNavigation(hum)
        return
    end

    -- Continuously face target mob when Safe Kill Aura / native Auto M1 / Farm is active (never in Rage mode, looting, or while dodging away)
    local wantFaceRoot = (not rageAuraOn) and (not lootWalkGoal) and (safeAuraOn or autoM1On or questAutoActive or normalFarmActive)
    local desiredFaceRoot = nil
    if wantFaceRoot then
        local auraRange = math.clamp((Options.KillAuraRange and Options.KillAuraRange.Value) or 22, 5, 25)
        local _, wInfo = getEquippedWeaponInfo()
        local faceLimit = (wInfo and wInfo.Projectile and tonumber(wInfo.Projectile.Range)) or math.max(auraRange + 6, 36)
        desiredFaceRoot = findFaceTargetRoot(hrp.Position, faceLimit)
    end

    if not questAutoActive and not normalFarmActive and not lootAutoActive then
        walkState.faceRoot = desiredFaceRoot
        questWalkGoal = nil
        lootWalkGoal = nil
        clearWalkNavigation(hum)
        return
    end

    local avoidOn = Toggles.FarmAvoidAttacks and Toggles.FarmAvoidAttacks.Value
    local margin = (Options.FarmAvoidMargin and Options.FarmAvoidMargin.Value) or 3
    local nowClk = os.clock()
    local hazardSnap = avoidOn and buildHazardSnapshot(nowClk, margin) or nil

    if lootWalkGoal and lootWalkGoal.pos then
        walkState.faceRoot = nil
        local gPos = lootWalkGoal.pos
        local lDistXZ = Vector3.new(gPos.X - hrp.Position.X, 0, gPos.Z - hrp.Position.Z).Magnitude
        local stopDist = (lootWalkGoal.kind == "chest") and 9.5 or 3.5
        if lDistXZ > stopDist then
            stepWalkToward(char, hrp, hum, gPos, nil, hazardSnap)
        else
            stopWalkMove(hum)
            if lootWalkGoal.kind == "chest" and lootWalkGoal.obj then
                tryOpenChestImmediate(lootWalkGoal.obj, nowClk)
            elseif lootWalkGoal.kind == "drop" then
                lootWalkGoal.arrivedAt = lootWalkGoal.arrivedAt or nowClk
            end
        end
        return
    end

    local escapingHazard = false
    if lockedMob and lockedMob.Parent and lockedRoot and lockedRoot.Parent and lockedHum and lockedHum.Health > 0 then
        local distOffset = (Options.FarmDist and Options.FarmDist.Value) or 8
        local mode = (Options.FarmMode and Options.FarmMode.Value) or "Direct Walk"
        local myHazardPen = (hazardSnap and #hazardSnap > 0) and evalHazardSnapshot(hazardSnap, hrp.Position) or 0

        if myHazardPen > 0 then
            escapingHazard = true
            local safePos = findSafeFarmPosition(hrp.Position, lockedRoot.Position, distOffset, margin, char, lockedMob, hrp.Position, hazardSnap)
            stepWalkToward(char, hrp, hum, safePos, lockedMob, hazardSnap)
        elseif mode == "Circle Strafe (Walk)" then
            orbitAngle = (orbitAngle + dt * 2.2) % (math.pi * 2)
            local dirVec = Vector3.new(math.cos(orbitAngle), 0, math.sin(orbitAngle))
            local desired = lockedRoot.Position + dirVec * distOffset
            if hazardSnap and #hazardSnap > 0 and evalHazardSnapshot(hazardSnap, desired) > 0 then
                local expanded = nil
                for _, extraR in ipairs({ 4, 8, 12, 16, 22, 30, 40, 52, 65, 80, 96 }) do
                    local cand = lockedRoot.Position + dirVec * (distOffset + extraR)
                    if evalHazardSnapshot(hazardSnap, cand) <= 0
                        and not castSolidObstacleRay(hrp.Position + Vector3.new(0, 0.8, 0), Vector3.new(cand.X - hrp.Position.X, 0, cand.Z - hrp.Position.Z), char, lockedMob)
                    then
                        expanded = cand
                        break
                    end
                end
                desired = expanded or findSafeFarmPosition(desired, lockedRoot.Position, distOffset, margin, char, lockedMob, desired, hazardSnap)
            end
            stepWalkToward(char, hrp, hum, desired, lockedMob, hazardSnap)
        else
            local distXZ = Vector3.new(lockedRoot.Position.X - hrp.Position.X, 0, lockedRoot.Position.Z - hrp.Position.Z).Magnitude
            if distXZ > (distOffset + 1.2) or math.abs(lockedRoot.Position.Y - hrp.Position.Y) > 18 then
                local awayXZ = Vector3.new(hrp.Position.X - lockedRoot.Position.X, 0, hrp.Position.Z - lockedRoot.Position.Z)
                local approachOff = (awayXZ.Magnitude > 0.25) and (awayXZ.Unit * math.max(distOffset * 0.75, 4)) or Vector3.zero
                local goalPt = lockedRoot.Position + approachOff
                local goalBlockedByHazard = hazardSnap and #hazardSnap > 0 and evalHazardSnapshot(hazardSnap, goalPt) > 0
                if goalBlockedByHazard then
                    local aheadBlocked = awayXZ.Magnitude > 0.5
                        and evalHazardSnapshot(hazardSnap, hrp.Position - awayXZ.Unit * math.min(6, awayXZ.Magnitude)) > 0
                    if aheadBlocked or distXZ <= math.max(distOffset + 18, 28) then
                        -- Already safely outside active hazard around target; hold ground and keep facing instead of oscillating
                        stopWalkMove(hum)
                    else
                        goalPt = findSafeFarmPosition(goalPt, lockedRoot.Position, distOffset, margin, char, lockedMob, hrp.Position, hazardSnap)
                        stepWalkToward(char, hrp, hum, goalPt, lockedMob, hazardSnap)
                    end
                else
                    stepWalkToward(char, hrp, hum, goalPt, lockedMob, hazardSnap)
                end
            else
                stopWalkMove(hum)
            end
        end
    elseif questWalkGoal then
        local qDistXZ = Vector3.new(questWalkGoal.X - hrp.Position.X, 0, questWalkGoal.Z - hrp.Position.Z).Magnitude
        local tol = questWalkTolerance or 8
        if qDistXZ > tol then
            stepWalkToward(char, hrp, hum, questWalkGoal, nil, hazardSnap)
        else
            stopWalkMove(hum)
        end
    else
        clearWalkNavigation(hum)
    end

    -- Release forced LookVector facing during hazard escape or backward movement so MovementController never applies RestrictedWalk/AttackingUntil slow
    if desiredFaceRoot and not escapingHazard then
        if walkState.moveDir then
            local toFaceXZ = Vector3.new(desiredFaceRoot.Position.X - hrp.Position.X, 0, desiredFaceRoot.Position.Z - hrp.Position.Z)
            if toFaceXZ.Magnitude > 0.5 and walkState.moveDir:Dot(toFaceXZ.Unit) < -0.08 then
                walkState.faceRoot = nil
            else
                walkState.faceRoot = desiredFaceRoot
            end
        else
            walkState.faceRoot = desiredFaceRoot
        end
    else
        walkState.faceRoot = nil
    end
end))

task.spawn(function()
    while alive() do
        local now = os.clock()
        local char = LocalPlayer.Character
        local hrp = getCharacterRoot(char)
        local hum = char and char:FindFirstChildOfClass("Humanoid")

        if char and hrp and hum and hum.Health > 0 and not questTeleportBusy then
            local questAutoActive = Toggles.AutoFarmQuest and Toggles.AutoFarmQuest.Value
            local normalFarmActive = Toggles.AutoFarm and Toggles.AutoFarm.Value
            local travelingToBoard = questBoardTrip.active
            local openChestsOn = Toggles.AutoOpenChests and Toggles.AutoOpenChests.Value
            local collectDropsOn = Toggles.AutoCollectDrops and Toggles.AutoCollectDrops.Value
            local rageAuraOn = isRageKillAuraActive()

            if Toggles.AutoM1 then
                local canAutoM1 = SettingsCtrlMod ~= nil or WeaponController ~= nil
                local wantDis = rageAuraOn or (not canAutoM1)
                if Toggles.AutoM1.Disabled ~= wantDis or (rageAuraOn and Toggles.AutoM1.Value) then
                    syncKillAuraRageUiLock()
                end
            end

            -- Sync Ascendia's native AutoM1 setting (disabled when Rage Kill Aura is active or walking to board)
            local wantNativeM1 = (not travelingToBoard) and (not rageAuraOn) and ((Toggles.AutoM1 and Toggles.AutoM1.Value) or questAutoActive or normalFarmActive)
            if wantNativeM1 then
                syncNativeAutoM1(true)
            elseif lastSyncedGameAutoM1 ~= nil then
                syncNativeAutoM1(origPlayerAttrs.AutoM1 == true)
            end

            if travelingToBoard then
                lockedMob, lockedRoot, lockedHum, lockedMobMode, lockedQuestId = nil, nil, nil, nil, nil
                questWalkGoal = nil
                lootWalkGoal = nil
            else
                -- Open any own Quest Chest already within ChestReach (~11 studs), even while fighting in combat
                if openChestsOn then
                    tryOpenNearbyOwnChests(hrp.Position, now)
                end

                -- Validate or clear active lootWalkGoal
                if lootWalkGoal then
                    if lootWalkGoal.kind == "chest" then
                        if not openChestsOn or not isOwnUnopenedChest(lootWalkGoal.obj) then
                            lootWalkGoal = nil
                        else
                            local _, livePos = getChestIdAndPos(lootWalkGoal.obj)
                            if livePos then lootWalkGoal.pos = livePos else lootWalkGoal = nil end
                        end
                    elseif lootWalkGoal.kind == "drop" then
                        local d = activeDrops[lootWalkGoal.id]
                        if not collectDropsOn or not d then
                            lootWalkGoal = nil
                        elseif lootWalkGoal.arrivedAt and (now - lootWalkGoal.arrivedAt) >= 1.4 then
                            dropAttemptUntil[lootWalkGoal.id] = now + 8
                            lootWalkGoal = nil
                        end
                    end
                end

                -- Switch to Loot / Chest walk if no selected enemy is within 35 studs (LootSafeEnemyRadius)
                if openChestsOn or collectDropsOn then
                    local safeEnemyRad = (Options.LootSafeEnemyRadius and Options.LootSafeEnemyRadius.Value) or 35
                    local maxLootD = (Options.LootMaxDist and Options.LootMaxDist.Value) or 180
                    local enemyNearby = hasSelectedEnemyWithin(hrp.Position, safeEnemyRad, questAutoActive, normalFarmActive)

                    if lootWalkGoal then
                        if enemyNearby and (lootWalkGoal.kind ~= "chest" or (lootWalkGoal.pos - hrp.Position).Magnitude > 14) then
                            lootWalkGoal = nil
                        end
                    elseif not enemyNearby then
                        lootWalkGoal = findNearestLootTarget(hrp.Position, maxLootD, now)
                    end
                else
                    lootWalkGoal = nil
                end

                if lootWalkGoal then
                    lockedMob, lockedRoot, lockedHum, lockedMobMode, lockedQuestId = nil, nil, nil, nil, nil
                    questWalkGoal = nil
                else
                    -- Auto Equip for Auto Farm / Auto Farm Quest / Rage Kill Aura (WeaponEquipped lives on Character)
                    local isWeaponEquipped = char:GetAttribute("WeaponEquipped") == true
                    if ((questAutoActive or normalFarmActive or rageAuraOn) and Toggles.FarmAutoEquip and Toggles.FarmAutoEquip.Value)
                        and WeaponController and type(WeaponController.Equip) == "function"
                    then
                        if not isWeaponEquipped and (now - lastEquipTryAt) >= 0.75 and char:GetAttribute("WeaponEquipCooldown") ~= true then
                            lastEquipTryAt = now
                            pcall(WeaponController.Equip, false)
                        end
                    end

                    -- Target resolution (sticky target lock + 0.25s throttled scan to avoid CPU spikes)
                    if not questAutoActive and not normalFarmActive then
                        lockedMob, lockedRoot, lockedHum, lockedMobMode, lockedQuestId = nil, nil, nil, nil, nil
                        questWalkGoal = nil
                    elseif not isLockedTargetValid(questAutoActive, normalFarmActive) and (now - lastTargetScanAt) >= 0.25 then
                        lastTargetScanAt = now
                        lockedMob, lockedRoot, lockedHum, lockedMobMode, lockedQuestId = nil, nil, nil, nil, nil
                        questWalkGoal = nil

                        if questAutoActive then
                            local qChoice, qMob, qRoot, summary = selectBestActiveQuestTarget(hrp.Position)
                            currentQuestSummary = summary or "Idle"
                            if qChoice then
                                if qChoice.kind == "Visit" and typeof(qChoice.spot) == "Vector3" then
                                    questWalkGoal = qChoice.spot
                                    questWalkTolerance = 4
                                elseif qChoice.kind == "Defeat" and qMob and qRoot then
                                    lockedMob = qMob
                                    lockedRoot = qRoot
                                    lockedHum = qMob:FindFirstChildOfClass("Humanoid")
                                    lockedMobMode = "quest"
                                    lockedQuestId = qChoice.id
                                    lockedQuestMobType = qChoice.mobType
                                elseif qChoice.kind == "WaitMob" and typeof(qChoice.waitPos) == "Vector3" then
                                    if (qChoice.waitPos - hrp.Position).Magnitude > 16 then
                                        questWalkGoal = qChoice.waitPos
                                        questWalkTolerance = 14
                                    end
                                end
                            end
                        elseif normalFarmActive then
                            local fMob, fRoot = findNearestFarmMob(hrp.Position)
                            if fMob and fRoot then
                                lockedMob = fMob
                                lockedRoot = fRoot
                                lockedHum = fMob:FindFirstChildOfClass("Humanoid")
                                lockedMobMode = "farm"
                            end
                        end
                    end

                    -- Rage Kill Aura direct combat swings (without game's native AutoM1; WeaponEquipped lives on Character)
                    if rageAuraOn
                        and char:GetAttribute("WeaponEquipped") == true
                        and WeaponController and type(WeaponController.Use) == "function"
                    then
                        local _, wInfo = getEquippedWeaponInfo()
                        local hasRageTarget = false
                        if wInfo and wInfo.Projectile then
                            local maxR = tonumber(wInfo.Projectile.Range) or 200
                            local rMode = (Options.KillAuraMode and Options.KillAuraMode.Value) or "Mobs Only"
                            local pChoice = (Options.SilentHitPart and Options.SilentHitPart.Value) or "Head"
                            hasRageTarget = (findNearestRangedTarget(hrp.Position, maxR, rMode, pChoice, true)
                                or findNearestRangedTarget(hrp.Position, maxR, rMode, pChoice, false)) ~= nil
                        else
                            local auraRange = math.clamp((Options.KillAuraRange and Options.KillAuraRange.Value) or 22, 5, 28)
                            hasRageTarget = #collectAuraTargets(hrp.Position, auraRange, nil, false) > 0
                        end
                        if hasRageTarget then
                            pcall(WeaponController.Use)
                        end
                    end

                    -- Auto Cast Ready Skills
                    if Toggles.AutoSkills.Value and SkillsController and type(SkillsController.GetOwned) == "function" and type(SkillsController.Cast) == "function" then
                        local skDelay = (Options.SkillDelay and Options.SkillDelay.Value) or 0.6
                        if now - lastSkillAt >= skDelay then
                            lastSkillAt = now
                            local okOwned, owned = pcall(SkillsController.GetOwned)
                            if okOwned and type(owned) == "table" then
                                for k, v in pairs(owned) do
                                    local sid = type(v) == "string" and v or (type(k) == "string" and v == true and k) or nil
                                    if sid then
                                        local cdOk, cd = true, 0
                                        if type(SkillsController.GetCooldown) == "function" then
                                            cdOk, cd = pcall(SkillsController.GetCooldown, sid)
                                        end
                                        if cdOk and (tonumber(cd) or 0) <= 0 then
                                            pcall(SkillsController.Cast, sid)
                                            break
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        -- Movement & Jump attributes + Humanoid enforcement
        if Toggles.InfSprint and Toggles.InfSprint.Value then
            if LocalPlayer:GetAttribute("FreeSprint") ~= true then
                LocalPlayer:SetAttribute("FreeSprint", true)
            end
        end
        if Toggles.WalkSpeedEnabled and Toggles.WalkSpeedEnabled.Value then
            LocalPlayer:SetAttribute("WalkSpeedBonus", (Options.WalkSpeedBonus and Options.WalkSpeedBonus.Value) or 0)
        end
        if Toggles.ReduceDashCD and Toggles.ReduceDashCD.Value then
            local cdVal = ((Options.DashCooldownReduction and Options.DashCooldownReduction.Value) or 60) / 100
            local spdVal = ((Options.DashSpeedBonusVal and Options.DashSpeedBonusVal.Value) or 20) / 100
            LocalPlayer:SetAttribute("DashCooldownBonus", cdVal)
            LocalPlayer:SetAttribute("DashSpeedBonus", spdVal)
            LocalPlayer:SetAttribute("DashStaminaBonus", 1)
        end
        if hum and hum.Health > 0 then
            captureJumpState(hum)
            if Toggles.JumpPowerEnabled and Toggles.JumpPowerEnabled.Value then
                hum.UseJumpPower = true
                hum.JumpPower = (Options.JumpPowerVal and Options.JumpPowerVal.Value) or 70
            end
        end

        task.wait(0.05)
    end
end)
end

-- ============================================================================
-- QUESTS, QUICK SELL, QUICK BANK & BEACON ATTUNE ACTIONS
-- ============================================================================
do
local function isEquippedMap(dataFolder)
    local eqMap = {}
    local eq = dataFolder and dataFolder:FindFirstChild("Equipment")
    if not eq then return eqMap end
    for _, desc in ipairs(eq:GetDescendants()) do
        if desc:IsA("StringValue") and desc.Value ~= "" then
            if not (desc.Parent and desc.Parent.Name == "VanityMode") then
                eqMap[desc.Value] = true
            end
        end
    end
    return eqMap
end

local function isBoolVal(inst, name)
    local c = inst:FindFirstChild(name)
    return c and c:IsA("ValueBase") and c.Value == true
end

local function getNumVal(inst, name)
    local c = inst:FindFirstChild(name)
    return (c and c:IsA("ValueBase") and tonumber(c.Value)) or 0
end

local function getStrVal(inst, name)
    local c = inst:FindFirstChild(name)
    return (c and c:IsA("ValueBase") and tostring(c.Value)) or ""
end

local function isItemProtected(item, eqMap)
    if eqMap[item.Name] then return true end
    if item:GetAttribute("Equipped") == true
        or item:GetAttribute("Favorited") == true
        or item:GetAttribute("Favourite") == true
        or item:GetAttribute("Locked") == true
        or item:GetAttribute("Bound") == true
        or item:GetAttribute("Starter") == true
        or item:GetAttribute("Untradeable") == true
    then
        return true
    end
    if isBoolVal(item, "Equipped")
        or isBoolVal(item, "Favorited")
        or isBoolVal(item, "Favourite")
        or isBoolVal(item, "Locked")
        or isBoolVal(item, "Bound")
        or isBoolVal(item, "Starter")
        or isBoolVal(item, "Untradeable")
    then
        return true
    end
    if getNumVal(item, "UpgradeLevel") > 0 or getNumVal(item, "Merge") > 0 then
        return true
    end
    if item:FindFirstChild("GrantedById") ~= nil then
        return true
    end
    return false
end

local sellingBusy = false
local function quickSellByRarities(manualNotify)
    if sellingBusy or not RaritiesMod then return end
    sellingBusy = true
    pcall(function()
        local data = LocalPlayer:FindFirstChild("Data")
        local inv = data and data:FindFirstChild("Inventory")
        if not inv then return end

        local selRarities = (Options.SellRarityFilter and Options.SellRarityFilter.Value) or {}
        local catChoice = (Options.SellCategoryFilter and Options.SellCategoryFilter.Value) or "All"
        local eqMap = isEquippedMap(data)

        local folderByShow = {
            All = { Weapons = true, Armors = true, Accessories = true },
            Weapons = { Weapons = true },
            Armor = { Armors = true },
            Accessories = { Accessories = true },
        }
        local allowedFolders = folderByShow[catChoice] or folderByShow.All

        local toSell = {}
        for folderName in pairs(allowedFolders) do
            local folder = inv:FindFirstChild(folderName)
            if folder then
                for _, item in ipairs(folder:GetChildren()) do
                    if not isItemProtected(item, eqMap) then
                        local itemId = getStrVal(item, "ItemId")
                        if itemId ~= "" then
                            local _, rarity, itemData = RaritiesMod.FindItem(itemId)
                            if rarity and selRarities[rarity] == true and itemData
                                and itemData.Untradeable ~= true
                                and itemData.Sellable ~= false
                                and type(itemData.SellValue) == "number" and itemData.SellValue > 0
                            then
                                table.insert(toSell, {
                                    inst = item,
                                    category = folderName,
                                    key = item.Name,
                                    rarity = rarity,
                                    price = itemData.SellValue,
                                })
                            end
                        end
                    end
                end
            end
        end

        local soldTotal, earnedTotal = 0, 0
        for _, entry in ipairs(toSell) do
            if not alive() then break end
            local liveEq = isEquippedMap(data)
            if entry.inst and entry.inst.Parent and not isItemProtected(entry.inst, liveEq) then
                local ok, res = netRequest("Sell", {
                    Action = "Sell",
                    Category = entry.category,
                    Key = entry.key,
                    Amount = 1,
                })
                if ok and type(res) == "table" and res.ok then
                    soldTotal = soldTotal + (tonumber(res.Amount) or 1)
                    earnedTotal = earnedTotal + (tonumber(res.Marks) or entry.price)
                elseif manualNotify and type(res) == "table" and res.message then
                    Library:Notify({ Title = tr("notSellTitle") .. " (" .. entry.rarity .. ")", Description = tostring(res.message), Type = "Warning", Time = 3 })
                    break
                end
                task.wait(0.08)
            end
        end

        if manualNotify then
            if soldTotal > 0 then
                Library:Notify({
                    Title = tr("notSellTitle"),
                    Description = tr("notSellSold", soldTotal, earnedTotal),
                    Type = "Success",
                    Time = 3,
                })
            else
                Library:Notify({ Title = tr("notSellTitle"), Description = tr("notSellNone"), Type = "Info", Time = 2 })
            end
        end
    end)
    sellingBusy = false
end
_G.__ExiumAscQuickSell = quickSellByRarities

local function findBeaconWorldPos(id)
    local br = Workspace:FindFirstChild("Beacons")
    local bObj = br and br:FindFirstChild(id)
    if bObj then
        if bObj:IsA("Model") and bObj.PrimaryPart then
            return bObj.PrimaryPart.Position
        end
        local okP, piv = pcall(function() return bObj:GetPivot().Position end)
        if okP and piv then return piv end
    end
    if BeaconsDataMod then
        if type(BeaconsDataMod.Gates) == "function" then
            local okG, gates = pcall(BeaconsDataMod.Gates)
            if okG and type(gates) == "table" then
                for _, g in ipairs(gates) do
                    if g:GetAttribute("BeaconId") == id or g.Name == id then
                        return g.PrimaryPart and g.PrimaryPart.Position or g:GetPivot().Position
                    end
                end
            end
        end
        local info = BeaconsDataMod.List and BeaconsDataMod.List[id]
        if info then
            if typeof(info.Arrive) == "Vector3" then return info.Arrive end
            if typeof(info.At) == "Vector3" then return info.At end
            if type(info.Ring) == "table" and typeof(info.Ring.Centre) == "Vector3" then return info.Ring.Centre end
        end
    end
    if id == "TowerGate" then
        local tg = Workspace:FindFirstChild("TowerGrounds")
        local tl = tg and tg:FindFirstChild("TowerLandmark")
        if tl then
            local okT, p = pcall(function() return tl:GetPivot().Position end)
            if okT and p then return Vector3.new(p.X, 80, p.Z) end
        end
    end
    return nil
end

local function getBoardWorldPos(boardId)
    if QuestsDataMod then
        if type(QuestsDataMod.BoardModels) == "function" then
            local ok, bm = pcall(QuestsDataMod.BoardModels)
            if ok and type(bm) == "table" and bm[boardId] then
                local okB, cf = pcall(bm[boardId].GetBoundingBox, bm[boardId])
                if okB and cf then return cf.Position end
            end
        end
        if type(QuestsDataMod.DungeonBoards) == "function" then
            local ok, db = pcall(QuestsDataMod.DungeonBoards)
            if ok and type(db) == "table" then
                for _, m in pairs(db) do
                    if m:GetAttribute("BoardId") == boardId then
                        local okB, cf = pcall(m.GetBoundingBox, m)
                        if okB and cf then return cf.Position end
                    end
                end
            end
        end
    end
    local qb = Workspace:FindFirstChild("QuestBoards")
    local bObj = qb and qb:FindFirstChild(boardId)
    if bObj then
        local okP, piv = pcall(function() return bObj:GetPivot().Position end)
        if okP and piv then return piv end
    end
    if boardId == "Town" then
        local ts = Workspace:FindFirstChild("TownSquare")
        local tb = ts and ts:FindFirstChild("QuestBoard")
        if tb then
            local okT, piv = pcall(function() return tb:GetPivot().Position end)
            if okT and piv then return piv end
        end
    end
    return findBeaconWorldPos(boardId)
end

local function countBoardActiveQuests(activeF)
    if not activeF then return 0 end
    local defs = QuestsDataMod and QuestsDataMod.Definitions or {}
    local cnt = 0
    for _, ch in ipairs(activeF:GetChildren()) do
        local def = defs[ch.Name]
        if not def or not def.Outside then
            cnt = cnt + 1
        end
    end
    return cnt
end

local questBusy = false
local questRejectUntil = {}

finishQuestBoardTrip = function()
    if questBusy then return end
    questBusy = true
    pcall(function()
        local data = LocalPlayer:FindFirstChild("Data")
        local prog = data and data:FindFirstChild("Progression")
        local lvlObj = prog and prog:FindFirstChild("Level")
        local playerLevel = (lvlObj and lvlObj:IsA("ValueBase") and tonumber(lvlObj.Value)) or questBoardTrip.playerLevel or 1
        local qData = data and data:FindFirstChild("Quests")
        local activeF = qData and qData:FindFirstChild("Active")
        local maxActive = (QuestsDataMod and QuestsDataMod.MaxActive) or 3
        local activeCount = countBoardActiveQuests(activeF)

        local takenCount = 0
        for _, item in ipairs(questBoardTrip.eligible or {}) do
            if not alive() then break end
            if countBoardActiveQuests(activeF) >= maxActive or activeCount >= maxActive then break end
            local okReq, res = netRequest("Quests", { Action = "Take", Id = item.id })
            if okReq and type(res) == "table" and res.ok then
                takenCount = takenCount + 1
                activeCount = activeCount + 1
                Library:Notify({
                    Title = tr("notQuestTakenTitle"),
                    Description = string.format("%s (Lv.%d <= Lv.%d)", tostring((item.def and item.def.Name) or item.id), item.req, playerLevel),
                    Type = "Success",
                    Time = 3,
                })
            else
                questRejectUntil[item.id] = os.clock() + 120
                if questBoardTrip.manualNotify and type(res) == "table" and res.message then
                    Library:Notify({ Title = tr("notQuestTitle"), Description = tostring(res.message), Type = "Warning", Time = 2 })
                end
            end
            task.wait(0.22)
        end

        if questBoardTrip.manualNotify and takenCount == 0 then
            Library:Notify({ Title = tr("notQuestTitle"), Description = tr("notQuestNoneTaken", tostring(questBoardTrip.boardId)), Type = "Info", Time = 2 })
        end
    end)

    questBoardTrip.active = false
    questBoardTrip.takingNow = false
    questBoardTrip.eligible = {}
    questBusy = false
end

local function takeEligibleQuests(manualNotify)
    if questBusy or questBoardTrip.takingNow or not QuestsDataMod then return end
    if questBoardTrip.active and not manualNotify then
        -- Already walking toward the board; refresh board position if it just streamed in
        if questBoardTrip.boardId and (os.clock() - questBoardTrip.lastPosRefresh) >= 0.5 then
            questBoardTrip.lastPosRefresh = os.clock()
            local livePos = getBoardWorldPos(questBoardTrip.boardId)
            if livePos then questBoardTrip.boardPos = livePos end
        end
        return
    end

    local char = LocalPlayer.Character
    local hrp = getCharacterRoot(char)
    if not hrp then return end

    local data = LocalPlayer:FindFirstChild("Data")
    local prog = data and data:FindFirstChild("Progression")
    local lvlObj = prog and prog:FindFirstChild("Level")
    local playerLevel = (lvlObj and lvlObj:IsA("ValueBase") and tonumber(lvlObj.Value)) or 1

    local qData = data and data:FindFirstChild("Quests")
    local activeF = qData and qData:FindFirstChild("Active")
    local takenF = qData and qData:FindFirstChild("Taken")
    local activeCount = countBoardActiveQuests(activeF)
    local maxActive = QuestsDataMod.MaxActive or 3

    if activeCount >= maxActive then
        if manualNotify then
            Library:Notify({ Title = tr("notQuestTitle"), Description = tr("notQuestFull", activeCount, maxActive), Type = "Info", Time = 2 })
        end
        return
    end

    -- Board Visit Timing check (Auto mode only)
    local boardMode = (Options.QuestBoardMode and Options.QuestBoardMode.Value) or "Wait Until 3 Done (0/3)"
    if (not manualNotify) and boardMode == "Wait Until 3 Done (0/3)" and activeCount > 0 then
        return
    end

    local boardChoice = (Options.QuestBoardSelect and Options.QuestBoardSelect.Value) or "Nearest Board"
    local boardId = boardChoice
    if boardId == "Nearest Board" then
        if type(QuestsDataMod.NearestBoard) == "function" then
            boardId = QuestsDataMod.NearestBoard(hrp.Position)
        end
        if not boardId and QuestsDataMod.BoardOrder then
            local bestD = math.huge
            for _, cid in ipairs(QuestsDataMod.BoardOrder) do
                local bp = findBeaconWorldPos(cid)
                if bp then
                    local dd = (bp - hrp.Position).Magnitude
                    if dd < bestD then bestD = dd; boardId = cid end
                end
            end
        end
        boardId = boardId or QuestsDataMod.HomeBoard or "Town"
    end

    local serverNow = Workspace:GetServerTimeNow()
    local offers = {}
    local okW, win = pcall(QuestsDataMod.Window, serverNow)
    if okW and win then
        local okO, list = pcall(QuestsDataMod.Offers, win, boardId)
        if okO and type(list) == "table" then
            for _, qId in ipairs(list) do table.insert(offers, qId) end
        end
    end
    if Toggles.IncludeMinibossQuests and Toggles.IncludeMinibossQuests.Value
        and type(QuestsDataMod.MinibossHour) == "function"
        and type(QuestsDataMod.MinibossOffers) == "function"
    then
        local okH, hr = pcall(QuestsDataMod.MinibossHour, serverNow)
        if okH and hr then
            local okM, mList = pcall(QuestsDataMod.MinibossOffers, hr, boardId)
            if okM and type(mList) == "table" then
                for _, qId in ipairs(mList) do table.insert(offers, qId) end
            end
        end
    end

    -- Pre-filter eligible quests BEFORE walking to the board
    local defs = QuestsDataMod.Definitions or {}
    local nowClk = os.clock()
    local eligible = {}
    for _, qId in ipairs(offers) do
        local alreadyActive = (activeF and activeF:FindFirstChild(qId) ~= nil) or (takenF and takenF:FindFirstChild(qId) ~= nil)
        local skipped = not manualNotify and questRejectUntil[qId] and nowClk < questRejectUntil[qId]
        local def = defs[qId]
        local reqLevel = (def and tonumber(def.LevelRequirement)) or 1
        if not alreadyActive and not skipped and reqLevel <= playerLevel then
            table.insert(eligible, { id = qId, def = def, req = reqLevel })
        end
    end

    if #eligible == 0 then
        if manualNotify then
            Library:Notify({ Title = tr("notQuestTitle"), Description = tr("notQuestNoneAvail", tostring(boardId), playerLevel), Type = "Info", Time = 2 })
        end
        return
    end

    local boardPos = getBoardWorldPos(boardId)
    if not boardPos then
        if manualNotify then
            Library:Notify({ Title = tr("notQuestTitle"), Description = tr("notQuestNoBoard", tostring(boardId)), Type = "Warning", Time = 3 })
        end
        return
    end

    questBoardTrip.boardId = boardId
    questBoardTrip.boardPos = boardPos
    questBoardTrip.eligible = eligible
    questBoardTrip.playerLevel = playerLevel
    questBoardTrip.manualNotify = manualNotify == true
    questBoardTrip.startedAt = os.clock()
    questBoardTrip.lastPosRefresh = os.clock()
    questBoardTrip.takingNow = false
    questBoardTrip.active = true
    lastTargetScanAt = 0

    local distXZ = Vector3.new(boardPos.X - hrp.Position.X, 0, boardPos.Z - hrp.Position.Z).Magnitude
    if distXZ <= 20 then
        questBoardTrip.takingNow = true
        task.spawn(finishQuestBoardTrip)
    end
end
_G.__ExiumAscTakeQuestsNow = takeEligibleQuests

local function attuneBeacon(id, suppressReturn)
    if not id or id == "" then return false, "Geçersiz Beacon" end
    local info = BeaconsDataMod and BeaconsDataMod.List and BeaconsDataMod.List[id]
    if info and info.Stop then
        Library:Notify({ Title = tr("notBeaconTitle"), Description = tr("notBeaconStop", tostring(id)), Type = "Info", Time = 2 })
        return false, "Stop node"
    end
    if BeaconsCtrlMod and type(BeaconsCtrlMod.Attuned) == "function" and BeaconsCtrlMod.Attuned(id) then
        Library:Notify({ Title = tr("notBeaconTitle"), Description = tr("notBeaconAlready", tostring(id)), Type = "Info", Time = 2 })
        return true, "Already attuned"
    end

    local char = LocalPlayer.Character
    local hrp = getCharacterRoot(char)
    local prevCFrame = hrp and hrp.CFrame
    local didTp = false

    local useTp = (not Toggles.TpIfBeaconFar) or Toggles.TpIfBeaconFar.Value
    if useTp and hrp then
        local bPos = findBeaconWorldPos(id)
        if bPos then
            if (bPos - hrp.Position).Magnitude > 14 then
                didTp = true
                questTeleportBusy = true
                pcall(LocalPlayer.RequestStreamAroundAsync, LocalPlayer, bPos)
                hrp.CFrame = CFrame.new(bPos + Vector3.new(0, 4, 0))
                hrp.AssemblyLinearVelocity = Vector3.zero
                task.wait(0.45)
                -- Re-check after streaming if TowerGate / model streamed in with exact PrimaryPart
                local br = Workspace:FindFirstChild("Beacons")
                local exactObj = br and br:FindFirstChild(id)
                local exactPos = exactObj and ((exactObj:IsA("Model") and exactObj.PrimaryPart and exactObj.PrimaryPart.Position) or exactObj:GetPivot().Position)
                if exactPos and (exactPos - hrp.Position).Magnitude > 14 then
                    hrp.CFrame = CFrame.new(exactPos + Vector3.new(0, 4, 0))
                    hrp.AssemblyLinearVelocity = Vector3.zero
                    task.wait(0.35)
                end
            end
        else
            Library:Notify({ Title = tr("notBeaconTitle"), Description = tr("notBeaconMissing", tostring(id)), Type = "Warning", Time = 3 })
            return false, "Not streamed"
        end
    end

    local ok, res = netRequest("Beacons", { Action = "Attune", Id = id })
    if didTp and not suppressReturn and prevCFrame and hrp and hrp.Parent then
        hrp.CFrame = prevCFrame
        hrp.AssemblyLinearVelocity = Vector3.zero
    end
    questTeleportBusy = false

    if ok and type(res) == "table" and res.ok == true and not res.locked and res.blessed ~= false then
        Library:Notify({ Title = tr("notBeaconOkTitle"), Description = tr("notBeaconOkDesc", tostring(id)), Type = "Success", Time = 3 })
        return true
    end
    local msg = (type(res) == "table" and (res.message or res.error or (res.blessed == false and "Blessed / locked"))) or tostring(res)
    Library:Notify({ Title = tr("notBeaconTitle") .. " (" .. id .. ")", Description = tostring(msg), Type = "Warning", Time = 3 })
    return false, msg
end
_G.__ExiumAscAttuneBeacon = attuneBeacon

local function attuneAllBeacons()
    local char = LocalPlayer.Character
    local hrp = getCharacterRoot(char)
    local startCFrame = hrp and hrp.CFrame
    local order = (BeaconsDataMod and BeaconsDataMod.Order) or beaconList
    local okCnt = 0
    for _, id in ipairs(order) do
        if not alive() then break end
        local info = BeaconsDataMod and BeaconsDataMod.List and BeaconsDataMod.List[id]
        local already = BeaconsCtrlMod and type(BeaconsCtrlMod.Attuned) == "function" and BeaconsCtrlMod.Attuned(id)
        if not already and not (info and info.Stop) then
            local ok = attuneBeacon(id, true)
            if ok then okCnt = okCnt + 1 end
            task.wait(0.4)
        end
    end
    if startCFrame and hrp and hrp.Parent then
        pcall(function()
            hrp.CFrame = startCFrame
            hrp.AssemblyLinearVelocity = Vector3.zero
        end)
    end
    questTeleportBusy = false
    Library:Notify({ Title = tr("notBeaconTitle"), Description = tr("notBeaconAllDesc", okCnt), Type = okCnt > 0 and "Success" or "Info", Time = 3 })
end
_G.__ExiumAscAttuneAllBeacons = attuneAllBeacons

local function refreshBankInfo(manualNotify)
    local ok, res = netRequest("Bank", { Action = "List" })
    if ok and type(res) == "table" and type(res.Bank) == "table" then
        local b = res.Bank
        local used = tonumber(b.Used) or 0
        local places = tonumber(b.Places) or 0
        pcall(function()
            bankStatCard:SetValue(string.format("%d / %d", used, places), used >= places and "FULL" or "READY", used >= places and "Warning" or "Success")
        end)
        if manualNotify then
            Library:Notify({ Title = tr("notBankTitle"), Description = tr("notBankCap", used, places), Type = "Info", Time = 2 })
        end
        return b
    elseif manualNotify then
        local msg = (type(res) == "table" and res.message) or tostring(res)
        Library:Notify({ Title = tr("notBankTitle"), Description = tostring(msg), Type = "Warning", Time = 3 })
    end
    return nil
end
_G.__ExiumAscRefreshBank = refreshBankInfo

local function depositMaterialsToBank()
    local data = LocalPlayer:FindFirstChild("Data")
    local inv = data and data:FindFirstChild("Inventory")
    local mats = inv and inv:FindFirstChild("Materials")
    if not mats then
        Library:Notify({ Title = tr("notBankTitle"), Description = tr("notBankNoMats"), Type = "Warning", Time = 2 })
        return
    end
    local moved = 0
    for _, val in ipairs(mats:GetChildren()) do
        if not alive() then break end
        if val:IsA("ValueBase") and (tonumber(val.Value) or 0) > 0 then
            local ok, res = netRequest("Bank", {
                Action = "Deposit",
                Category = "Materials",
                Key = val.Name,
                Amount = tonumber(val.Value),
            })
            if ok and type(res) == "table" and res.ok then
                moved = moved + 1
            elseif type(res) == "table" and res.message then
                Library:Notify({ Title = tr("notBankTitle"), Description = tostring(res.message), Type = "Warning", Time = 3 })
                break
            end
            task.wait(0.12)
        end
    end
    refreshBankInfo(false)
    Library:Notify({ Title = tr("notBankTitle"), Description = tr("notBankDep", moved), Type = moved > 0 and "Success" or "Info", Time = 3 })
end
_G.__ExiumAscDepositMaterials = depositMaterialsToBank

-- Background slow loop for AutoQuestTake, Active Quest UI sync & AutoSellJunk
local lastAutoQuestAt = 0
local lastAutoSellAt = 0
task.spawn(function()
    while alive() do
        local now = os.clock()

        pcall(function()
            local data = LocalPlayer:FindFirstChild("Data")
            local qData = data and data:FindFirstChild("Quests")
            local activeF = qData and qData:FindFirstChild("Active")
            local maxAct = (QuestsDataMod and QuestsDataMod.MaxActive) or 3
            if activeF and QuestsDataMod and QuestsDataMod.Definitions then
                local parts = {}
                local children = activeF:GetChildren()
                for _, ch in ipairs(children) do
                    local def = QuestsDataMod.Definitions[ch.Name]
                    local obj = def and def.Objective
                    local prog = (ch:IsA("ValueBase") and tonumber(ch.Value)) or 0
                    local need = (obj and tonumber(obj.Count)) or 1
                    local tag = (obj and (obj.Mob or obj.Label)) or ch.Name
                    table.insert(parts, string.format("%s %d/%d", tostring(tag), prog, need))
                end
                local text = #parts > 0 and table.concat(parts, " | ") or "No Active Quests"
                activeQuestCard:SetValue(text, string.format("%d/%d", #children, maxAct), #children > 0 and "Accent" or "Info")
            end
        end)

        if Toggles.AutoQuestTake and Toggles.AutoQuestTake.Value and (now - lastAutoQuestAt) >= 1.5 then
            lastAutoQuestAt = now
            takeEligibleQuests(false)
        end
        local sellDelay = (Options.AutoSellInterval and Options.AutoSellInterval.Value) or 6
        if Toggles.AutoSellJunk and Toggles.AutoSellJunk.Value and (now - lastAutoSellAt) >= sellDelay then
            lastAutoSellAt = now
            quickSellByRarities(false)
        end
        task.wait(0.5)
    end
end)

onCleanup(function()
    questBoardTrip.active = false
    questBoardTrip.takingNow = false
    lootWalkGoal = nil
    table.clear(activeDrops)
    _G.__ExiumAscQuickSell = nil
    _G.__ExiumAscTakeQuestsNow = nil
    _G.__ExiumAscAttuneBeacon = nil
    _G.__ExiumAscAttuneAllBeacons = nil
    _G.__ExiumAscRefreshBank = nil
    _G.__ExiumAscDepositMaterials = nil
end)
end

-- ============================================================================
-- MAIN RENDER LOOP (Telemetry, ESP for Players + Mobs/Bosses + World, Lighting)
-- ============================================================================
do
local startTime = os.clock()
local frames = 0
local lastTel = os.clock()
local lastWorldScan = 0
local worldTargets = {}

trackConn(RunService.RenderStepped:Connect(function()
    if not alive() then return end
    local cam = Workspace.CurrentCamera
    if not cam then return end

    local now = os.clock()
    local vp = cam.ViewportSize
    local center = vp * 0.5
    local camPos = cam.CFrame.Position

    -- 1. Telemetry
    frames = frames + 1
    if now - lastTel >= 0.5 then
        local fps = math.floor(frames / (now - lastTel) + 0.5)
        frames = 0
        lastTel = now
        local ping = 0
        pcall(function() ping = math.floor(Stats.Network.ServerStatsItem["Data Ping"]:GetValue()) end)
        local elapsed = math.floor(now - startTime)
        local upStr = string.format("%02d:%02d", math.floor(elapsed / 60), elapsed % 60)
        local alMobs = Workspace:FindFirstChild("Alive") and Workspace.Alive:FindFirstChild("Mobs")
        local mobCount = alMobs and #alMobs:GetChildren() or 0
        pcall(function()
            fpsStat:SetValue(tostring(fps) .. " FPS", fps >= 50 and "SMOOTH" or "LOW", fps >= 50 and "Success" or "Warning")
            pingStat:SetValue(tostring(ping) .. " ms", ping <= 100 and "GOOD" or "HIGH", ping <= 100 and "Info" or "Warning")
            mobsStat:SetValue(tostring(mobCount))
            uptimeStat:SetValue(upStr)
            fpsBar:SetValue(math.min(fps, 60), 60, tostring(fps) .. " FPS")
            Library:SetWatermark(string.format("ExiumHub | Ascendia Online | %d FPS | %dms", fps, ping))
        end)

        -- Boss Timers (Dashboard StatCards + HUD Snapshot)
        local bsRootTel = ReplicatedStorage:FindFirstChild("BossSpawns")
        if bsRootTel then
            local srvNow = Workspace:GetServerTimeNow()
            local cfgs = bsRootTel:GetChildren()
            table.sort(cfgs, function(a, b) return a.Name < b.Name end)
            local hudRows = {}
            for _, cfg in ipairs(cfgs) do
                local mobType = tostring(cfg:GetAttribute("MobType") or cfg.Name)
                local isAlive = cfg:GetAttribute("Alive") == true
                local respawnAt = cfg:GetAttribute("RespawnAt") or 0
                local diff = respawnAt - srvNow
                local valStr, badgeStr, badgeCol, txtCol
                if cfg:GetAttribute("NoRespawn") then
                    valStr, badgeStr, badgeCol, txtCol = "DEFEATED", "DONE", "Info", Color3.fromRGB(160, 165, 185)
                elseif isAlive or diff <= 0 then
                    valStr, badgeStr, badgeCol, txtCol = "ALIVE", "SPAWNED", "Success", Color3.fromRGB(95, 230, 145)
                else
                    valStr = string.format("%d:%02d", math.floor(diff / 60), math.floor(diff % 60))
                    badgeStr, badgeCol, txtCol = "WAIT", "Warning", Color3.fromRGB(255, 195, 85)
                end
                local card = bossDashStats[cfg.Name]
                if card then
                    pcall(function() card:SetValue(valStr, badgeStr, badgeCol) end)
                end
                table.insert(hudRows, { text = string.format("%-11s : %s", mobType, valStr), color = txtCol })
            end

            local showHud = Toggles.BossTimerHud and Toggles.BossTimerHud.Value and #hudRows > 0
            if bossHudBg and bossHudBorder and bossHudTitle then
                if showHud then
                    local hudX = 20
                    local hudY = (Options.BossHudPosY and Options.BossHudPosY.Value) or 140
                    local hudW = 215
                    local hudH = 30 + #hudRows * 17
                    bossHudBg.Visible = true
                    bossHudBg.Position = Vector2.new(hudX, hudY)
                    bossHudBg.Size = Vector2.new(hudW, hudH)
                    bossHudBorder.Visible = true
                    bossHudBorder.Position = Vector2.new(hudX, hudY)
                    bossHudBorder.Size = Vector2.new(hudW, hudH)
                    bossHudTitle.Visible = true
                    bossHudTitle.Position = Vector2.new(hudX + 10, hudY + 6)
                    for idx, ln in ipairs(bossHudLines) do
                        local r = hudRows[idx]
                        if ln and r then
                            ln.Visible = true
                            ln.Position = Vector2.new(hudX + 10, hudY + 24 + (idx - 1) * 17)
                            ln.Text = r.text
                            ln.Color = r.color
                        elseif ln then
                            ln.Visible = false
                        end
                    end
                else
                    bossHudBg.Visible = false
                    bossHudBorder.Visible = false
                    bossHudTitle.Visible = false
                    for _, ln in ipairs(bossHudLines) do if ln then ln.Visible = false end end
                end
            end
        end
    end

    -- Quick hide check for Boss Timer HUD if toggled off between ticks
    if Toggles.BossTimerHud and not Toggles.BossTimerHud.Value and bossHudBg and bossHudBg.Visible then
        bossHudBg.Visible = false
        if bossHudBorder then bossHudBorder.Visible = false end
        if bossHudTitle then bossHudTitle.Visible = false end
        for _, ln in ipairs(bossHudLines) do if ln then ln.Visible = false end end
    end

    -- 2. FOV Circle & Crosshair
    if silentFovCircle then
        silentFovCircle.Visible = Toggles.SilentAim.Value and Toggles.SilentUseFov.Value
        silentFovCircle.Position = center
        silentFovCircle.Radius = Options.SilentFovRadius.Value
        silentFovCircle.Color = Options.SilentFovColor.Value
    end
    if chLineH and chLineV then
        local showCh = Toggles.CrosshairEnabled.Value
        chLineH.Visible = showCh
        chLineV.Visible = showCh
        if showCh then
            local sz = Options.CrosshairSize.Value
            local col = Options.CrosshairColor.Value
            chLineH.From = center - Vector2.new(sz, 0)
            chLineH.To = center + Vector2.new(sz, 0)
            chLineH.Color = col
            chLineV.From = center - Vector2.new(0, sz)
            chLineV.To = center + Vector2.new(0, sz)
            chLineV.Color = col
        end
    end

    -- 3. Lighting & Environment
    if Toggles.NoFog.Value then
        Lighting.FogEnd = 100000
        local atm = Lighting:FindFirstChildOfClass("Atmosphere")
        if atm then atm.Density = 0; atm.Haze = 0 end
    end
    if Toggles.Fullbright.Value then
        Lighting.Brightness = 2.2
        Lighting.GlobalShadows = false
        Lighting.Ambient = Color3.fromRGB(190, 190, 190)
        Lighting.OutdoorAmbient = Color3.fromRGB(190, 190, 190)
    end
    if Toggles.TimeChanger.Value then
        Lighting.ClockTime = Options.TimeValue.Value
    end

    -- 3B. Disable Attack Animations (keeps IsPlaying=true so damage & combo never break)
    if Toggles.DisableAttackAnim and Toggles.DisableAttackAnim.Value then
        local myChar = LocalPlayer.Character
        local myHum = myChar and myChar:FindFirstChildOfClass("Humanoid")
        local myAnim = myHum and myHum:FindFirstChildOfClass("Animator")
        if myAnim then
            for _, tr in ipairs(myAnim:GetPlayingAnimationTracks()) do
                if tr.Priority.Value >= Enum.AnimationPriority.Action.Value and tr.WeightCurrent > 0.01 then
                    pcall(tr.AdjustWeight, tr, 0.0001, 0)
                end
            end
        end
    end

    -- Disable Attack / Hit Particles & Weapon Trails (throttled every 0.15s for 0 FPS overhead)
    if Toggles.DisableCombatVfx and Toggles.DisableCombatVfx.Value and (now - (GENV.__ExiumAscLastFxCull or 0)) >= 0.15 then
        GENV.__ExiumAscLastFxCull = now
        local containers = {
            Workspace:FindFirstChild("ClientVFX"),
            Workspace:FindFirstChild("Temp"),
            LocalPlayer.Character,
        }
        for _, rootObj in ipairs(containers) do
            if rootObj then
                for _, desc in ipairs(rootObj:GetDescendants()) do
                    if (desc:IsA("ParticleEmitter") or desc:IsA("Trail") or desc:IsA("Beam")) and desc.Enabled then
                        if origDisabledFx[desc] == nil then
                            origDisabledFx[desc] = true
                        end
                        desc.Enabled = false
                    end
                end
            end
        end
    end

    -- 4. Clean stale ESP entries + Gather valid Player + Mob/Boss candidates
    local activeKeys = {}
    local glowCandidates = {} -- sorted by distance for Roblox 31-Highlight cap

    -- 4A. Players ESP
    local pEspOn = Toggles.PlayerESPEnabled.Value
    local pMaxDist = Options.PlayerEspMaxDist.Value
    local pCfg = {
        boxStyle = Options.EspBoxStyle.Value,
        boxFill = Toggles.EspBoxFill.Value,
        boxColor = Options.EspBoxColor.Value,
        boxFillAlpha = Options.EspBoxFillAlpha.Value,
        showName = Toggles.EspName.Value,
        nameColor = Options.EspNameColor.Value,
        showHp = Toggles.EspHealth.Value,
        showHpText = Toggles.EspHealthText.Value,
        showDist = Toggles.EspDistance.Value,
        showTool = Toggles.EspTool.Value,
        showSkeleton = Toggles.EspSkeleton.Value,
        skeletonColor = Options.EspSkeletonColor.Value,
        showHeadDot = Toggles.EspHeadDot.Value,
        showTracer = Toggles.EspTracer.Value,
        tracerColor = Options.EspTracerColor.Value,
        tracerOrigin = Options.EspTracerOrigin.Value,
    }

    if pEspOn then
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer then
                local char = plr.Character
                local hum = char and char:FindFirstChildOfClass("Humanoid")
                local root = getCharacterRoot(char)
                if char and hum and hum.Health > 0 and root then
                    local dist = (root.Position - camPos).Magnitude
                    if dist <= pMaxDist then
                        activeKeys[plr] = true
                        local head = char:FindFirstChild("Head")
                        local disp = plr.DisplayName ~= "" and plr.DisplayName or plr.Name
                        local held = char:FindFirstChildOfClass("Tool")
                        renderEntityEsp(plr, char, hum, root.Position, head, dist, disp, held and held.Name or nil, pCfg, cam, vp, center)

                        if Toggles.EspGlow.Value then
                            table.insert(glowCandidates, {
                                key = plr,
                                char = char,
                                dist = dist,
                                color = Options.EspGlowColor.Value,
                                style = Options.EspGlowStyle.Value,
                                alpha = Options.EspGlowAlpha.Value / 100,
                            })
                        end
                    end
                end
            end
        end
    end

    -- 4B. Mob & Boss ESP (exact Player ESP style + Multi-Select Entity Filter)
    local mEspOn = Toggles.MobESPEnabled.Value
    local mMaxDist = Options.MobEspMaxDist.Value
    local mFilter = Options.MobEspFilter.Value
    local mBoxCol = Options.MobEspColor.Value
    local bossGold = Toggles.MobBossHighlight.Value
    local bossCol = Options.MobBossColor.Value

    if mEspOn then
        local al = Workspace:FindFirstChild("Alive")
        local mf = al and al:FindFirstChild("Mobs")
        if mf then
            for _, mob in ipairs(mf:GetChildren()) do
                if mob:IsA("Model") then
                    local hum = mob:FindFirstChildOfClass("Humanoid")
                    local root = getCharacterRoot(mob)
                    if hum and hum.Health > 0 and root then
                        local baseName = getMobBaseName(mob)
                        if matchesEntityFilter(mFilter, mob, baseName) then
                            local dist = (root.Position - camPos).Magnitude
                            if dist <= mMaxDist then
                                activeKeys[mob] = true
                                local boss = isMobBoss(mob, baseName)
                                local useBoxCol = (boss and bossGold) and bossCol or mBoxCol
                                local mCfg = {
                                    boxStyle = Options.MobEspBoxStyle.Value,
                                    boxFill = Toggles.MobEspBoxFill.Value,
                                    boxColor = useBoxCol,
                                    boxFillAlpha = Options.MobEspBoxFillAlpha.Value,
                                    showName = Toggles.MobEspName.Value,
                                    nameColor = (boss and bossGold) and bossCol or Options.MobEspNameColor.Value,
                                    showHp = Toggles.MobEspHealth.Value,
                                    showHpText = Toggles.MobEspHealthText.Value,
                                    showDist = Toggles.MobEspDistance.Value,
                                    showTool = false,
                                    showSkeleton = Toggles.MobEspSkeleton.Value,
                                    skeletonColor = Options.MobEspSkeletonColor.Value,
                                    showHeadDot = Toggles.MobEspHeadDot.Value,
                                    showTracer = Toggles.MobEspTracer.Value,
                                    tracerColor = Options.MobEspTracerColor.Value,
                                    tracerOrigin = Options.MobEspTracerOrigin.Value,
                                }
                                local head = mob:FindFirstChild("Head")
                                local label = boss and ("[BOSS] " .. baseName) or baseName
                                renderEntityEsp(mob, mob, hum, root.Position, head, dist, label, nil, mCfg, cam, vp, center)

                                if Toggles.MobEspGlow.Value then
                                    table.insert(glowCandidates, {
                                        key = mob,
                                        char = mob,
                                        dist = dist,
                                        color = (boss and bossGold) and bossCol or Options.MobEspGlowColor.Value,
                                        style = Options.MobEspGlowStyle.Value,
                                        alpha = Options.MobEspGlowAlpha.Value / 100,
                                    })
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- Hide inactive ESP drawings & stale entries
    for key, entry in pairs(entityEspCache) do
        if not activeKeys[key] then
            hideEntityEsp(entry)
            if typeof(key) == "Instance" and not key.Parent then
                entityEspCache[key] = nil
            end
        end
    end

    -- Apply Highlights capped at closest 26 entities
    local allowGlow = {}
    if #glowCandidates > 0 then
        table.sort(glowCandidates, function(a, b) return a.dist < b.dist end)
        for i = 1, math.min(#glowCandidates, 26) do
            local c = glowCandidates[i]
            allowGlow[c.key] = c
        end
    end

    for k, hl in pairs(entityHighlights) do
        if not allowGlow[k] then
            pcall(function() hl:Destroy() end)
            entityHighlights[k] = nil
        end
    end

    for k, c in pairs(allowGlow) do
        local hl = entityHighlights[k]
        if not hl or hl.Adornee ~= c.char or not hl.Parent then
            if hl then pcall(function() hl:Destroy() end) end
            hl = Instance.new("Highlight")
            hl.Adornee = c.char
            hl.Parent = c.char
            entityHighlights[k] = hl
        end
        hl.FillColor = c.color
        hl.OutlineColor = c.color
        if c.style == "ForceField" then
            hl.FillTransparency = 0.82
            hl.OutlineTransparency = 0
        elseif c.style == "Solid Chams" then
            hl.FillTransparency = c.alpha
            hl.OutlineTransparency = 1
        else
            hl.FillTransparency = c.alpha
            hl.OutlineTransparency = 0
        end
        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    end

    -- 5. World & Loot ESP Refresh (0.45s)
    if now - lastWorldScan >= 0.45 then
        lastWorldScan = now
        table.clear(worldTargets)
        local maxWDist = Options.WorldEspMaxDist.Value

        local function scanFolder(folder, enabled, labelFn, col, filterFn)
            if not enabled or not folder then return end
            for _, obj in ipairs(folder:GetChildren()) do
                if not filterFn or filterFn(obj) then
                    local okPos, piv = pcall(function() return obj:GetPivot().Position end)
                    if okPos and piv and (piv - camPos).Magnitude <= maxWDist then
                        table.insert(worldTargets, { key = obj, pos = piv, label = labelFn(obj), color = col })
                    end
                end
            end
        end

        scanFolder(Workspace:FindFirstChild("QuestChests"), Toggles.ChestESP.Value, function(c)
            local qn = c:GetAttribute("QuestName") or c:GetAttribute("Tier") or c.Name
            return "[CHEST] " .. tostring(qn)
        end, Options.ChestColor.Value, function(c)
            return c:GetAttribute("OwnerUserId") == LocalPlayer.UserId
                and c:GetAttribute("OpenedAt") == nil
                and c:GetAttribute("Gone") ~= true
        end)

        if Toggles.DropESP.Value then
            local dropCol = Options.DropColor.Value
            for id, d in pairs(activeDrops) do
                if (d.pos - camPos).Magnitude <= maxWDist then
                    table.insert(worldTargets, {
                        key = "drop_" .. tostring(id),
                        dropId = id,
                        pos = d.pos,
                        label = "[DROP] " .. tostring(d.name),
                        color = dropCol,
                    })
                end
            end
            for _, obj in ipairs(Workspace:GetChildren()) do
                if obj:IsA("Folder") and (obj.Name == "ItemDrop" or obj.Name == "SkillDrop" or obj.Name == "Pickup") then
                    local anchorPart = obj:FindFirstChildWhichIsA("BasePart", true)
                    if anchorPart and (anchorPart.Position - camPos).Magnitude <= maxWDist then
                        local dup = false
                        for _, existing in ipairs(worldTargets) do
                            if (existing.pos - anchorPart.Position).Magnitude < 2 then dup = true; break end
                        end
                        if not dup then
                            table.insert(worldTargets, {
                                key = obj,
                                pos = anchorPart.Position,
                                label = "[" .. string.upper(obj.Name) .. "]",
                                color = dropCol,
                            })
                        end
                    end
                end
            end
        end

        scanFolder(Workspace:FindFirstChild("Beacons"), Toggles.BeaconESP.Value, function(b)
            return "[BEACON] " .. b.Name
        end, Options.BeaconColor.Value)

        if Toggles.BossSpawnESP.Value then
            local bs = ReplicatedStorage:FindFirstChild("BossSpawns")
            if bs then
                for _, cfg in ipairs(bs:GetChildren()) do
                    local pos = cfg:GetAttribute("Position") or cfg:GetAttribute("SpawnPosition") or cfg:GetAttribute("Center")
                    if typeof(pos) == "Vector3" and (pos - camPos).Magnitude <= maxWDist then
                        table.insert(worldTargets, {
                            key = cfg,
                            pos = pos,
                            label = "[SPAWN] " .. cfg.Name,
                            color = Options.BossSpawnColor.Value,
                        })
                    end
                end
            end
        end
    end

    local activeWorldKeys = {}
    for _, t in ipairs(worldTargets) do
        local keyAlive = t.key ~= nil and (typeof(t.key) ~= "Instance" or t.key.Parent ~= nil) and (t.dropId == nil or activeDrops[t.dropId] ~= nil)
        if keyAlive then
            local vpPos, onScreen = cam:WorldToViewportPoint(t.pos)
            if onScreen and vpPos.Z > 0 then
                activeWorldKeys[t.key] = true
                local txt = getWorldText(t.key)
                if txt then
                    txt.Visible = true
                    txt.Position = Vector2.new(vpPos.X, vpPos.Y)
                    txt.Text = string.format("%s (%dm)", t.label, math.floor((t.pos - camPos).Magnitude))
                    txt.Color = t.color
                end
            end
        end
    end
    for k, txt in pairs(worldEspCache) do
        if not activeWorldKeys[k] and txt then
            txt.Visible = false
        end
    end
end))
end

Library:Notify({
    Title = "ExiumHub | Ascendia Online",
    Description = tr("notLoaded"),
    Type = "Success",
    Time = 4,
})
