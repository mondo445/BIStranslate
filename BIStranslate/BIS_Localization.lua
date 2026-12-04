-- BIS_Localization.lua
-- UI text localization. English source text is the key; the zhCN table
-- holds the Chinese wording. Loaded first in the .toc so BISTL() exists
-- before any other file calls it.

BISLocale = {}

-- ============================================================================
-- ENGLISH (enUS) — default fallback
-- ============================================================================
BISLocale.enUS = BISLocale.enUS or {}
local L_enUS = BISLocale.enUS

L_enUS["Chinese"] = "Chinese"
L_enUS["English"] = "English"
L_enUS["Korean"] = "Korean"
L_enUS["Japanese"] = "Japanese"
L_enUS["Russian"] = "Russian"
L_enUS["German"] = "German"
L_enUS["French"] = "French"
L_enUS["Spanish"] = "Spanish"
L_enUS["Portuguese"] = "Portuguese"
L_enUS["Detected Addon Users:"] = "Detected Addon Users:"
L_enUS["Translate Unknown Item Names"] = "Translate Unknown Item Names"
L_enUS["Enable Glossary (Zh/En)"] = "Enable Glossary (Zh/En)"
L_enUS["Always Show Original Message"] = "Always Show Original Message"
L_enUS["Split Long Messages"] = "Split Long Messages"
L_enUS["Enable Bilingual Output"] = "Enable Bilingual Output"
L_enUS["Whisper"] = "Whisper"
L_enUS["Party"] = "Party"
L_enUS["Say"] = "Say"
L_enUS["Guild"] = "Guild"
L_enUS["Raid"] = "Raid"
L_enUS["Yell"] = "Yell"
L_enUS["Battleground"] = "Battleground"
L_enUS["Zone Channels"] = "Zone Channels"
L_enUS["Translate Monster/NPC Emotes"] = "Translate Monster/NPC Emotes"
L_enUS["Translate Player Emotes"] = "Translate Player Emotes"
L_enUS["Translate Battleground Messages"] = "Translate Battleground Messages"
L_enUS["Translate Combat Messages"] = "Translate Combat Messages"
L_enUS["Translate System Messages"] = "Translate System Messages"
L_enUS["Show Hidden Add-on Messages"] = "Show Hidden Add-on Messages"
L_enUS["Translate Quest Names"] = "Translate Quest Names"
L_enUS["Translate Enchantment Names"] = "Translate Enchantment Names"
L_enUS["Translate Messages During Login"] = "Translate Messages During Login"
L_enUS["Provider:"] = "Provider:"
L_enUS["OpenAI-Compatible"] = "OpenAI-Compatible"
L_enUS["Volcengine MT"] = "Volcengine MT"
L_enUS["AccessKey:"] = "AccessKey:"
L_enUS["SecretKey:"] = "SecretKey:"
L_enUS["Region:"] = "Region:"
L_enUS["Code Page:"] = "Code Page:"
L_enUS["Volcengine Machine Translation"] = "Volcengine Machine Translation"
L_enUS["Pause Translation While AFK"] = "Pause Translation While AFK"
L_enUS["Split Bilingual Messages"] = "Split Bilingual Messages"
L_enUS["Player Name Tooltips"] = "Player Name Tooltips"
L_enUS["Translating..."] = "Translating..."
L_enUS["Test message, please ignore."] = "Test message, please ignore."

-- Map incoming language code to locale table prefix used by LocExtension.
local LANG_TO_LOCALE = {
    ["zh"] = "zhCN",
    ["en"] = "enUS",
    ["ko"] = "koKR",
    ["ja"] = "jaJP",
    ["ru"] = "ruRU",
    ["de"] = "deDE",
    ["fr"] = "frFR",
    ["es"] = "esES",
    ["pt"] = "ptBR",
}

-- Resolve the correct locale table based on incoming language setting.
-- Falls back to enUS if not set or locale not found.
local function ResolveUILocale()
    -- 1) Use the user's chosen incoming language for UI localization.
    if BISDB and BISDB.incomingToLang and string.len(BISDB.incomingToLang) > 0 then
        local prefix = LANG_TO_LOCALE[BISDB.incomingToLang]
        if prefix and BISLocale[prefix] then
            return BISLocale[prefix]
        end
    end

    -- 2) Fall back to English.
    return BISLocale.enUS
end

-- The dynamic override in BISTL() takes priority at call time.
BISLocale.current = ResolveUILocale()

function BISTL(text)
    -- Resolve locale dynamically so changes to incoming language take effect immediately.
    local cur = ResolveUILocale()
    if cur and cur[text] then
        return cur[text]
    end
    return text
end

-- ============================================================================
-- Slash-command fallback help text — localized per language.
-- BIS_GetHelpText() returns a table of 14 strings for the 14 slash commands.
-- The slash commands themselves stay in English; descriptions are translated.
-- ============================================================================
local HELP_TEXTS = {
    enUS = {
        "Enable translation",
        "Disable translation",
        "Full status report",
        "Toggle debug logging",
        "Show recent debug log entries",
        "Clear the debug log",
        "Clear the translation cache",
        "List recent translations",
        "Open config panel",
        "Show or switch provider (openai|volc)",
        "Set Volcengine AK / SK / region / code page",
        "Dictionary: count, add <src> = <dst>, delete, clear",
        "Fix recent line <n> with your own text",
        "Send a test translation request",
        "Show item name table statistics",
        "Split long bilingual messages by channel: on|off",
    },
    zhCN = {
        "启用翻译",
        "禁用翻译",
        "完整状态报告",
        "切换调试日志",
        "显示最近的调试日志条目",
        "清除调试日志",
        "清除翻译缓存",
        "列出最近的翻译",
        "打开配置面板",
        "查看或切换服务商（openai|volc）",
        "设置火山引擎 AK / SK / 区域 / 代码页",
        "词典：计数、添加 <原文> = <译文>、删除、清空",
        "用你自己的译文修正最近第 n 条",
        "发送一条测试翻译请求",
        "显示物品名表统计",
        "按频道拆分长双语消息：on|off",
    },
    koKR = {
        "번역 활성화",
        "번역 비활성화",
        "전체 상태 보고서",
        "디버그 로깅 전환",
        "최근 디버그 로그 표시",
        "디버그 로그 지우기",
        "번역 캐시 지우기",
        "최근 번역 목록",
        "구성 패널 열기",
    },
    jaJP = {
        "翻訳を有効化",
        "翻訳を無効化",
        "全般ステータスレポート",
        "デバッグログの切り替え",
        "最近のデバッグログを表示",
        "デバッグログをクリア",
        "翻訳キャッシュをクリア",
        "最近の翻訳を一覧表示",
        "設定パネルを開く",
    },
    ruRU = {
        "Включить перевод",
        "Выключить перевод",
        "Полный отчёт о состоянии",
        "Переключить отладочный журнал",
        "Показать последние записи журнала",
        "Очистить отладочный журнал",
        "Очистить кеш переводов",
        "Список последних переводов",
        "Открыть панель настроек",
    },
    deDE = {
        "Übersetzung aktivieren",
        "Übersetzung deaktivieren",
        "Vollständiger Statusbericht",
        "Debug-Protokoll umschalten",
        "Neueste Debug-Protokolleinträge anzeigen",
        "Debug-Protokoll löschen",
        "Übersetzungscache löschen",
        "Neueste Übersetzungen auflisten",
        "Konfigurationspanel öffnen",
    },
    frFR = {
        "Activer la traduction",
        "Désactiver la traduction",
        "Rapport d'état complet",
        "Basculer la journalisation de débogage",
        "Afficher les derniers journaux de débogage",
        "Effacer le journal de débogage",
        "Effacer le cache de traduction",
        "Lister les traductions récentes",
        "Ouvrir le panneau de configuration",
    },
    esES = {
        "Habilitar traducción",
        "Deshabilitar traducción",
        "Informe completo del estado",
        "Alternar registro de depuración",
        "Mostrar entradas recientes del registro",
        "Limpiar el registro de depuración",
        "Limpiar la caché de traducciones",
        "Listar traducciones recientes",
        "Abrir panel de configuración",
    },
    ptBR = {
        "Habilitar tradução",
        "Desabilitar tradução",
        "Relatório completo do estado",
        "Alternar log de depuração",
        "Mostrar entradas recentes do log",
        "Limpar o log de depuração",
        "Limpar o cache de traduções",
        "Listar traduções recentes",
        "Abrir painel de configuração",
    },
}

-- Map incoming language code to locale table name.
local HELP_LOCALE_MAP = {
    ["zh"] = "zhCN",
    ["en"] = "enUS",
    ["ko"] = "koKR",
    ["ja"] = "jaJP",
    ["ru"] = "ruRU",
    ["de"] = "deDE",
    ["fr"] = "frFR",
    ["es"] = "esES",
    ["pt"] = "ptBR",
}

-- Get the localized help text table for the current language.
function BIS_GetHelpText()
    local langCode = BISDB and BISDB.incomingToLang or "en"
    local localeName = HELP_LOCALE_MAP[langCode] or "enUS"
    local list = HELP_TEXTS[localeName] or HELP_TEXTS.enUS
    -- Locales that only carry the original 9 strings fall back to English for
    -- the newer entries instead of printing nil.
    if table.getn(list) < table.getn(HELP_TEXTS.enUS) then
        local padded = {}
        for i = 1, table.getn(HELP_TEXTS.enUS) do
            padded[i] = list[i] or HELP_TEXTS.enUS[i]
        end
        return padded
    end
    return list
end
