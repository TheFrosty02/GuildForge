-- GuildForge - Classic Era + WoW: Forever; WoW-styled window, profession tabs, recipe reagents,
-- craft requests, shopping list, item tooltips, cooldowns, learnable recipes, summary-based syncing, settings
-- The release packager writes the git tag into the TOC; an unpackaged checkout still shows the placeholder.
-- Look the addon up by the folder WoW loaded it from: the modern lookup errors on an unknown name,
-- and an error here would stop the whole file (commands and minimap button included).
local addonName=...
local GetMetadata=(C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
local VERSION
if GetMetadata and type(addonName)=='string' then
  local ok,value=pcall(GetMetadata,addonName,'Version')
  if ok then VERSION=value end
end
if type(VERSION)~='string' or VERSION:find('@',1,true) then VERSION='dev' end
VERSION=VERSION:gsub('^v','')
-- Helper functions live in one table: WoW's Lua allows at most 200 locals at the top of a file. It's the
-- addon's private table, which WoW passes in second (and the tests use to look inside).
local GF=select(2,...)
if type(GF)~='table' then GF={} end
-- GuildForge's own words in the player's language (Locales/); English when a phrase has no translation.
-- {1}, {2}... in a phrase are filled from the arguments, in whatever order the translation needs them.
local function T(text,...)
  local s=GF.L and GF.L[text] or text
  if select('#',...)==0 then return s end
  local args={...}
  return (s:gsub('{(%d)}',function(i)
    local v=args[tonumber(i)]
    if v==nil then return '' end
    return tostring(v)
  end))
end
GF.T=T
-- Hidden guild addon-message channels. 1.4.0 moved to new ones and shares by ID only, so older versions and
-- 1.4.0 can't mix data; the old channel only carries version notices (see GF.heardLegacy).
local PREFIX='GFORGE2'          -- check-ins, roll calls, requests
local RECIPE_PREFIX='GFORGE2R'  -- recipe lists, reagents, cooldowns, trainer recipes
local LEGACY_PREFIX='GFORGE'    -- 1.3.x and older
local frame=CreateFrame('Frame')
local window, status, searchBox, scrollFrame, scrollContent
local headerIcon, headerTitle, headerSub, matsCheck, onlineCheck, sortButton
local minimapButton
local tabs={}
local selectedTab='All'
local selectedCrafter={}
local sectionCollapsed, recipeOpen = {}, {}
local recipeQueue, recipePending = {}, {}
local recipeSent, recipeReceived = 0, 0
local droppedMessages = 0
local addonVersions = {} -- nameId -> GuildForge version heard this session
local cdStampSeen = {} -- who -> last cooldown stamp we pulled for
local updatePending, sinceUpdate, sinceRoster = false, 0, 0
local activeSeen, guildOnline, guildLastSeen, guildMembers = {}, {}, {}, {}
local rosterHasOffline = false
-- Member data is stored per guild. Until the guild name loads, messages land here and merge in later.
local tempMembers, currentGuild = {}, nil
local fullQueuedAt, pullRequestedAt = {}, {}
local recipeIndex, indexDirty = nil, true
local professions={"Alchemy","Blacksmithing","Enchanting","Engineering","Leatherworking","Tailoring","Cooking","First Aid","Fishing","Herbalism","Mining","Skinning"}
local professionIcons={
  Alchemy='Interface\\Icons\\Trade_Alchemy',
  Blacksmithing='Interface\\Icons\\Trade_BlackSmithing',
  Enchanting='Interface\\Icons\\Trade_Engraving',
  Engineering='Interface\\Icons\\Trade_Engineering',
  Leatherworking='Interface\\Icons\\Trade_LeatherWorking',
  Tailoring='Interface\\Icons\\Trade_Tailoring',
  Cooking='Interface\\Icons\\INV_Misc_Food_15',
  ['First Aid']='Interface\\Icons\\Spell_Holy_SealOfSacrifice',
  Fishing='Interface\\Icons\\Trade_Fishing',
  Herbalism='Interface\\Icons\\Spell_Nature_NatureTouchGrow',
  Mining='Interface\\Icons\\Trade_Mining',
  Skinning='Interface\\Icons\\INV_Misc_Pelt_Wolf_01',
  All='Interface\\Icons\\INV_Misc_Book_09',
  Shopping='Interface\\Icons\\INV_Misc_Bag_08',
  Home='Interface\\Icons\\INV_Shirt_GuildTabard_01',
  Requests='Interface\\Icons\\INV_Misc_Note_01',
}
local specialTabs={All=T('All Professions'),Shopping=T('Shopping List'),Home=T('Guild Home'),Requests=T('Request Board')}
-- WoW: Forever runs on the modern (Midnight-era) API where many Classic globals moved into C_ namespaces.
-- Resolve each once so the same file runs on Classic Era and Forever.
local GetItemInfo=GetItemInfo or (C_Item and C_Item.GetItemInfo)
local GetItemIcon=GetItemIcon or (C_Item and C_Item.GetItemIconByID)
local GetItemInfoInstant=GetItemInfoInstant or (C_Item and C_Item.GetItemInfoInstant)
local GetItemCount=GetItemCount or (C_Item and C_Item.GetItemCount)
local GetSpellTexture=GetSpellTexture or (C_Spell and C_Spell.GetSpellTexture)
local GetSpellLink=GetSpellLink or (C_Spell and C_Spell.GetSpellLink)
local InsertChatLink=(ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
local SendChat=(C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
-- Midnight "secret values" can't be indexed or compared; treat them as unknown instead of erroring.
local function isSecret(value) return type(issecretvalue)=='function' and issecretvalue(value) end
function GF.spellName(id)
  if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
  return GetSpellInfo and (GetSpellInfo(id))
end
function GF.spellCooldown(id)
  if C_Spell and C_Spell.GetSpellCooldown then
    local cd=C_Spell.GetSpellCooldown(id)
    if type(cd)=='table' then return cd.startTime,cd.duration end
    return cd
  end
  if GetSpellCooldown then return GetSpellCooldown(id) end
end
function GF.itemCooldown(id)
  local fn=(C_Container and C_Container.GetItemCooldown) or GetItemCooldown
  if fn then return fn(id) end
end
function GF.knowsSpell(id)
  if IsPlayerSpell then return IsPlayerSpell(id) end
  return IsSpellKnown and IsSpellKnown(id)
end
-- The game names professions in the client's language ("Peletería", "Lederverarbeitung"), but GuildForge keys
-- tabs, saved data and guild messages by the English name. Skill-line IDs are the same in every language.
GF.SKILL_LINES={[171]='Alchemy',[164]='Blacksmithing',[333]='Enchanting',[202]='Engineering',[182]='Herbalism',
  [165]='Leatherworking',[186]='Mining',[393]='Skinning',[197]='Tailoring',[185]='Cooking',[129]='First Aid',[356]='Fishing'}
-- And back: a profession's skill line, which is how guild messages name it.
GF.SKILL_ID={}
for id,english in pairs(GF.SKILL_LINES) do GF.SKILL_ID[english]=id end
-- Apprentice spells, named like their profession (Herbalism's spell is "Herb Gathering", so it's listed by hand).
GF.PROFESSION_SPELLS={Alchemy=2259,Blacksmithing=2018,Enchanting=7411,Engineering=4036,Leatherworking=2108,
  Mining=2575,Skinning=8613,Tailoring=3908,Cooking=2550,['First Aid']=3273,Fishing=7620}
GF.HERBALISM_NAMES={'Kräuterkunde','Herboristería','Herboristerie','Herborismo','Erbalismo','Травничество','약초채집','草药学','草藥學'}
-- English profession name for a name (any language) or skill-line ID the game reports; nil if not a profession.
-- Names learned from your own professions (GetProfessionInfo gives the name and its skill line together).
GF.ownProfessionNames={}
function GF.englishProfession(name,skillLine)
  local english=skillLine and not isSecret(skillLine) and GF.SKILL_LINES[tonumber(skillLine) or 0]
  if type(name)=='string' and not isSecret(name) and english then GF.ownProfessionNames[name]=english end
  if english then return english end
  if type(name)~='string' or isSecret(name) then return nil end
  if professionIcons[name] and not specialTabs[name] then return name end
  if GF.ownProfessionNames[name] then return GF.ownProfessionNames[name] end
  if not GF.localNames then
    -- A name the game gives for two different professions can't be trusted (false = ambiguous).
    local map={}
    local function add(localName,english,trusted)
      if type(localName)~='string' or isSecret(localName) or localName=='' then return end
      if trusted or map[localName]==nil then map[localName]=english elseif map[localName]~=english then map[localName]=false end
    end
    local T=C_TradeSkillUI
    if T and T.GetTradeSkillDisplayName then
      for id,english in pairs(GF.SKILL_LINES) do local ok,n=pcall(T.GetTradeSkillDisplayName,id); if ok then add(n,english) end end
    end
    -- Apprentice spell names are the most reliable source, so they win.
    for english,spell in pairs(GF.PROFESSION_SPELLS) do local ok,n=pcall(GF.spellName,spell); if ok then add(n,english,true) end end
    for _,n in ipairs(GF.HERBALISM_NAMES) do add(n,'Herbalism',true) end
    GF.localNames=map
  end
  return GF.localNames[name] or nil
end
-- The skill list can name a profession differently from its spell and window (seen with Cooking on a Spanish
-- client). Such a profession was never found, so guildmates saw its skill as 0/0. A profession window knows its
-- skill line and rank: the one unrecognized skill with that same rank and maximum is the same profession.
-- Returns true when it learned a new name.
function GF.learnProfessionName(english,rank,maximum)
  rank,maximum=tonumber(rank),tonumber(maximum)
  if not (english and rank and maximum and maximum>0 and GetNumSkillLines and GetSkillLineInfo) then return false end
  local match
  for i=1,GetNumSkillLines() do
    local name,header,_,r,_,_,m=GetSkillLineInfo(i)
    if not header and type(name)=='string' and not isSecret(name) and tonumber(r)==rank and tonumber(m)==maximum then
      local known=GF.englishProfession(name)
      if known==english then return false end
      if not known then
        if match then return false end -- two candidates: can't tell which one it is
        match=name
      end
    end
  end
  if not match then return false end
  GF.ownProfessionNames[match]=english
  return true
end
-- A profession's name in your language, for display only (saved data and guild messages keep the English key):
-- its apprentice spell, else the game's name for its skill line, else the name learned from your own skill
-- lines; the English key when none of those answer.
GF.professionLabels={}
function GF.professionLabel(english)
  if type(english)~='string' then return english end
  if GF.professionLabels[english] then return GF.professionLabels[english] end
  local label
  local spell=GF.PROFESSION_SPELLS[english]
  if spell then
    local ok,n=pcall(GF.spellName,spell)
    if ok and type(n)=='string' and not isSecret(n) and n~='' then label=n end
  end
  local T=C_TradeSkillUI
  if not label and T and T.GetTradeSkillDisplayName then
    for id,e in pairs(GF.SKILL_LINES) do
      if e==english then
        local ok,n=pcall(T.GetTradeSkillDisplayName,id)
        if ok and type(n)=='string' and not isSecret(n) and n~='' then label=n end
      end
    end
  end
  if not label then for localName,e in pairs(GF.ownProfessionNames) do if e==english then label=localName; break end end end
  if not label then return english end
  GF.professionLabels[english]=label
  return label
end
local QUESTION_ICON='Interface\\Icons\\INV_Misc_QuestionMark'
-- A white circle (the portrait mask) so vertex colors show true; tinting a dark texture stays dark.
local DOT_TEXTURE='Interface\\CharacterFrame\\TempPortraitAlphaMask'
local BACKDROP_TEMPLATE=BackdropTemplateMixin and 'BackdropTemplate' or nil
local CONTENT_W=646
local update, refreshMinimap, selectTab
local clearMyData, handleSummary, handleAsk
local function releaseSearchFocus()
  if searchBox and searchBox:HasFocus() then searchBox:ClearFocus() end
end
-- requestUpdate: guild data changed (rebuild cached profession data and the tooltip index); requestRedraw: only
-- bags/time changed.
GF.dataVersion=0
GF.listeners={}
local function requestUpdate()
  updatePending=true; indexDirty=true; GF.dataVersion=GF.dataVersion+1
  for fn in pairs(GF.listeners) do pcall(fn) end
end
local function requestRedraw() updatePending=true end
local scanRecipes, queueRecipes
local db, recipeInfo, lastBroadcast= nil, nil, 0
local received, sent=0,0
local function settings() return GuildForgeDB and GuildForgeDB.settings or {} end
-- Routine messages respect quiet mode; pass always=true for replies to something the player did.
local function log(s,always)
  -- Everything also goes to the message log window, quiet mode or not, without chat colors.
  if GF.note then GF.note((tostring(s):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r',''))) end
  if not always and settings().quiet then return end
  print('|cffd8aa55GuildForge:|r '..tostring(s))
end
local function realm() return (GetRealmName and GetRealmName()) or 'Unknown' end
local cachedPlayer
-- WoW: Forever adds surnames, and UnitName may not match the name other players see on our messages.
-- GF.learnOwnName() records the name the server puts on our own messages, keyed by UnitName.
-- Forever (interface 16xxx) has one realm per ruleset, and the part after a '-' in a name is a surname, not a realm.
GF.forever=(function() local iface=GetBuildInfo and select(4,GetBuildInfo()); return type(iface)=='number' and iface>=16000 and iface<17000 end)()
local function playerName()
  if cachedPlayer then return cachedPlayer end
  local name,surname=UnitName('player')
  if name and not isSecret(name) then
    local learned=GuildForgeDB and GuildForgeDB.knownAs and GuildForgeDB.knownAs[name..'-'..realm()]
    -- On Forever, UnitName's second value is the surname.
    if GF.forever and type(surname)=='string' and not isSecret(surname) and surname~='' then name=name..' '..surname end
    cachedPlayer=learned or name
  end
  return cachedPlayer
end
-- Forever doesn't use realms: a character is its name alone, whatever realm the client reports.
local function key()
  if GF.forever then return playerName() or 'Unknown' end
  return (playerName() or 'Unknown')..'-'..realm()
end
local function now() return (time and time()) or 0 end
-- APIs format realms differently ("Living Flame" vs "LivingFlame", or none for your own realm),
-- so compare characters by a normalized name-realm id instead of the bare name.
-- Message headers drop spaces and punctuation from realm names ("Nek'Rosh" -> "NekRosh"), so compare letters and digits only.
local function normalizeRealm(server) return (server or ''):gsub('[^%w]',''):lower() end
local function splitName(name)
  if type(name)~='string' or isSecret(name) then return nil end
  -- Strip a suffix naming our own realm first, so hyphens in surnames or realm names don't split wrongly.
  local own=normalizeRealm(realm())
  local start=1
  while true do
    local dash=name:find('-',start,true)
    if not dash then break end
    if normalizeRealm(name:sub(dash+1))==own then name=name:sub(1,dash-1); break end
    start=dash+1
  end
  -- Forever: a name is "First" plus an optional surname ("First Surname" or "First-Surname"). The game
  -- can add the realm of a character reporting a different one ("First-Surname-CAMWOWUS2Realm2PvE");
  -- names never contain digits and these realms do, so stop at the first part with a digit.
  if GF.forever then
    local parts={}
    for part in name:gmatch('[^%s%-]+') do
      if part:find('%d') or #parts==2 then break end
      parts[#parts+1]=part
    end
    if #parts==0 then return nil end
    return table.concat(parts,' '),realm()
  end
  local character,server=name:match('^([^-]+)%-(.+)$')
  if not character then return name,realm() end
  return character,server
end
local function nameId(name)
  local character,server=splitName(name)
  if not character then return nil end
  if GF.forever then return (character:gsub('%s',''):lower()) end
  return character:gsub('%s',''):lower()..'-'..normalizeRealm(server)
end
-- "Bob" for your own realm, "Bob-Faerlina" for anyone from another realm; "Bob Smith" on Forever.
local function displayName(name)
  local character,server=splitName(name)
  if not character then return name end
  if normalizeRealm(server)==normalizeRealm(realm()) then return character end
  return character..'-'..server:gsub('%s','')
end
-- Our own guild addon messages echo back with the sender name the server uses for us.
function GF.learnOwnName(sender)
  local character=splitName(sender)
  local base=UnitName('player')
  if not character or character==cachedPlayer or not base or isSecret(base) then return end
  local oldKey=key()
  cachedPlayer=character
  local newKey=key()
  if GuildForgeDB then
    GuildForgeDB.knownAs=GuildForgeDB.knownAs or {}
    GuildForgeDB.knownAs[base..'-'..realm()]=character
  end
  if db and db[oldKey] then
    if not db[newKey] then db[newKey]=db[oldKey] end
    db[oldKey]=nil
  end
end
-- True when the addon-message sender is the character named in the payload, or the client hides the sender.
local function senderMatches(sender,who)
  if isSecret(sender) then return true end
  local id=nameId(sender)
  return id~=nil and id==nameId(who)
end
local function scan()
  local list,seen={},{}
  local valid={Alchemy=true,Blacksmithing=true,Enchanting=true,Engineering=true,Herbalism=true,Leatherworking=true,Mining=true,Skinning=true,Tailoring=true,Cooking=true,Fishing=true,['First Aid']=true}
  if GetNumSkillLines and GetSkillLineInfo then
    for i=1,GetNumSkillLines() do
      local name,header,_,rank,_,_,maximum=GetSkillLineInfo(i)
      name=not header and GF.englishProfession(name)
      if name and valid[name] and not seen[name] then
        seen[name]=true; list[#list+1]={name=name,rank=tonumber(rank) or 0,max=tonumber(maximum) or 0}
      end
    end
  end
  if GetProfessions and GetProfessionInfo then
    local slots={GetProfessions()}
    for _,slot in ipairs(slots) do
      if slot then
        local name,_,rank,maximum,_,_,skillLine=GetProfessionInfo(slot)
        name=GF.englishProfession(name,skillLine)
        if name and valid[name] and not seen[name] then
          seen[name]=true; list[#list+1]={name=name,rank=tonumber(rank) or 0,max=tonumber(maximum) or 0}
        end
      end
    end
  end
  -- Professions only a window could confirm (see GF.noteWindowSkill), with the skill that window showed.
  -- Unknown skill lines only come and go when you learn or unlearn something, so fewer than when it was
  -- saved means its line is gone: you unlearned it.
  local stored,unknown=GF.windowSkills(),GF.unknownSkillCount()
  for prof,s in pairs(stored) do
    if unknown and s.unknown and unknown<s.unknown then
      stored[prof]=nil
    elseif valid[prof] and not seen[prof] then
      if unknown and unknown>(s.unknown or 0) then s.unknown=unknown end
      seen[prof]=true; list[#list+1]={name=prof,rank=s.rank,max=s.max}
    end
  end
  table.sort(list,function(a,b) return a.name<b.name end)
  return list
end
-- How many skill lines aren't recognised as professions; nil while the list is empty or a section is
-- collapsed, when lines are hidden and the count means nothing.
function GF.unknownSkillCount()
  if not (GetNumSkillLines and GetSkillLineInfo) or GetNumSkillLines()==0 then return nil end
  local count=0
  for i=1,GetNumSkillLines() do
    local name,header,expanded=GetSkillLineInfo(i)
    if header then
      if not expanded then return nil end
    elseif not GF.englishProfession(name) then
      count=count+1
    end
  end
  return count
end
-- This character's professions confirmed only by their window, saved so later logins still share them.
function GF.windowSkills()
  if type(GuildForgeDB)~='table' or not playerName() then return {} end
  GuildForgeDB.windowSkills=GuildForgeDB.windowSkills or {}
  local k=key()
  GuildForgeDB.windowSkills[k]=GuildForgeDB.windowSkills[k] or {}
  return GuildForgeDB.windowSkills[k]
end
-- Saved data. 1.4.0 (schema 4) saves recipes by ID only; anything older is cleared once, keeping only the
-- window, minimap and tooltip settings. Names for the Discord bot are in GuildForgeNames (see GF.saveNames).
GF.SCHEMA=4
function GF.initDB()
  local old=type(GuildForgeDB)=='table' and GuildForgeDB or {}
  if old.schema~=GF.SCHEMA then
    local function keep(t) return type(t)=='table' and t or nil end
    GF.wasReset=next(old)~=nil
    GuildForgeDB={schema=GF.SCHEMA,settings=keep(old.settings),minimap=keep(old.minimap),ui=keep(old.ui)}
    GuildForgeNames=nil
  end
  GuildForgeDB.guilds=GuildForgeDB.guilds or {}
  -- Recipe details by profession and recipe ID: what it makes, its reagents and skill levels (the same for every
  -- crafter, so kept once), plus recipes seen at trainers.
  GuildForgeDB.recipeInfo=GuildForgeDB.recipeInfo or {}
  GuildForgeDB.minimap=GuildForgeDB.minimap or {angle=200,hide=false}
  GuildForgeDB.ui=GuildForgeDB.ui or {}
  GuildForgeDB.shopping=GuildForgeDB.shopping or {}
  GuildForgeDB.shoppingSlot=GuildForgeDB.shoppingSlot or 1
  GuildForgeDB.kits=GuildForgeDB.kits or {}
  GuildForgeDB.listNames=GuildForgeDB.listNames or {}
  GuildForgeDB.priorityRecipe=GuildForgeDB.priorityRecipe or {}
  GuildForgeDB.otherLists=GuildForgeDB.otherLists or {}
  GuildForgeDB.clearedLists=GuildForgeDB.clearedLists or {}
  GuildForgeDB.settings=GuildForgeDB.settings or {}
  -- Profession names learned on this client language, kept so the next login finds them before any window opens.
  GuildForgeDB.professionNames=GuildForgeDB.professionNames or {}
  local locale=GetLocale and GetLocale() or 'unknown'
  local learned=GuildForgeDB.professionNames[locale] or {}
  for name,english in pairs(GF.ownProfessionNames) do learned[name]=english end
  GuildForgeDB.professionNames[locale]=learned
  GF.ownProfessionNames=learned
  local s=GuildForgeDB.settings
  if s.scale==nil then s.scale=1 end
  if s.syncOnLogin==nil then s.syncOnLogin=true end
  if s.quiet==nil then s.quiet=false end
  if s.tooltips==nil then s.tooltips=true end
  if type(GuildForgeNames)~='table' then GuildForgeNames={} end
  db=tempMembers
  recipeInfo=GuildForgeDB.recipeInfo
  selectedTab=professionIcons[GuildForgeDB.ui.tab or ''] and GuildForgeDB.ui.tab or 'Home'
end
-- Your record keeps recipes and cooldowns only for professions you still have (after you drop one).
-- Returns whether any recipes, and whether any cooldowns, were removed.
function GF.dropRemovedProfessions(record)
  local has={}
  for _,p in ipairs(record.professions or {}) do has[p.name]=true end
  local recipesDropped,cooldownsDropped=false,false
  for prof in pairs(record.recipes or {}) do
    if not has[prof] then record.recipes[prof]=nil; recipesDropped=true end
  end
  for k,cd in pairs(record.cooldowns or {}) do
    if type(cd)=='table' and cd.prof and not has[cd.prof] then record.cooldowns[k]=nil; cooldownsDropped=true end
  end
  return recipesDropped,cooldownsDropped
end
local function save()
  if not db then GF.initDB() end
  if not playerName() or db==tempMembers then return end
  local name=key()
  local previous=db[name] or {}
  local professions=scan()
  db[name]={professions=professions,updated=now(),localPlayer=true,recipes=previous.recipes or {},cooldowns=previous.cooldowns or {},cdStamp=previous.cdStamp}
  if GF.professionHash(previous.professions)~=GF.professionHash(professions) then requestUpdate() end
  -- Right after login the skill list can briefly be empty; only prune once the game has reported skills.
  local loaded=#professions>0 or (GetNumSkillLines and GetNumSkillLines()>0)
  if #professions>0 then GF.skillNews(name,previous.professions,professions) end
  if loaded then
    local recipesDropped,cooldownsDropped=GF.dropRemovedProfessions(db[name])
    if cooldownsDropped then db[name].cdStamp=now() end
    if recipesDropped then requestUpdate() end
  end
end
-- WoW: Forever (Midnight-era API) blocks outgoing addon messages in some situations, such as combat in
-- instances. Messages wait until the lockdown lifts instead of failing and being dropped.
function GF.messagingBlocked()
  local C=C_ChatInfo
  if not C then return false end
  -- Blizzard only restricts addon chat in instances and combat. Outside those, send anyway: Classic Era
  -- answered these checks with a non-boolean, and Forever answers "restricted" with true nearly all the
  -- time while messages still arrive, so a check outside those must never freeze sharing.
  local inInstance=IsInInstance and IsInInstance()
  local inCombat=InCombatLockdown and InCombatLockdown()
  if not inInstance and not inCombat then return false end
  for _,name in ipairs({'AreOutgoingAddonChatMessagesRestricted','InChatMessagingLockdown'}) do
    local check=C[name]
    if check then
      local blocked=check()
      if blocked==true then return true end
    end
  end
  return false
end
-- Outgoing messages wait in one queue per channel and leave at Blizzard's pace (see GF.drainChannel), so the
-- game never has to refuse one. GF.profQueue: check-ins and requests; recipeQueue: recipe data; GF.legacyQueue:
-- version notices for 1.3.x and older.
GF.profQueue,GF.legacyQueue={},{}
local function addonSend(payload)
  if not (IsInGuild and IsInGuild()) then return false end
  GF.profQueue[#GF.profQueue+1]=payload
  return true
end
-- Recipe sync uses its own prefix and does not alter the proven profession protocol.
-- Actions: B/I/E full recipe list, D recipe details, H list summary, G pull request, C cooldown, R sync request.
-- Older clients ignore actions they don't know, so every addition stays compatible.
local craftable={Alchemy=true,Blacksmithing=true,Enchanting=true,Engineering=true,Leatherworking=true,Tailoring=true,Cooking=true,['First Aid']=true}
local function clean(value)
  -- '~' and '^' separate packed entries, so they can't appear inside a name.
  return tostring(value or ''):gsub('[|\r\n~%^]',' '):sub(1,110)
end
-- Order-sensitive checksum of a sorted recipe list; equal hashes mean the list doesn't need re-sending.
local function listHash(list)
  local h=#list
  for _,name in ipairs(list) do
    for i=1,#name do h=(h*31+name:byte(i))%16777213 end
    h=(h*31+10)%16777213
  end
  return h
end
-- Returns sent, throttled. Newer clients answer with a result code (0 = sent); older ones with false.
-- Messages sent and received and GuildForge's chat lines, newest last, as plain text: the message log window
-- shows them all and /gf debug the last few.
GF.trace={}
function GF.note(line)
  GF.trace[#GF.trace+1]=((date and date('%H:%M:%S')) or '')..'  '..line
  if #GF.trace>500 then table.remove(GF.trace,1) end
  GF.logDirty=true
end
-- A value as plain text for the log: hidden values say so.
function GF.plainText(value) if isSecret(value) then return '<hidden>' end return tostring(value) end
-- Shows a value in chat as plain text: hidden values say so, and '|' is doubled so chat doesn't read it as a code.
function GF.safeText(value) if isSecret(value) then return '<hidden>' end return (tostring(value):gsub('|','||')) end
function GF.rawSend(prefix,payload)
  local fn=(C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage
  if not fn then return false,false end
  local result=fn(prefix,payload,'GUILD')
  GF.note('sent '..payload..' -> '..tostring(result))
  if result==false then return false,true end
  if type(result)=='number' and result~=0 then
    local codes=Enum and Enum.SendAddonMessageResult
    local throttled=result==3 or result==8 or (codes and (result==codes.AddonMessageThrottle or result==codes.ChannelThrottle))
    return false,throttled and true or false
  end
  return true,false
end
-- One send budget shared by Village Command, GuildForge and GuildHold. The server limits all addon chat a
-- character sends, not each addon's, so separate budgets added up and set off "The number of messages that can
-- be sent is limited". Whichever addon loads first makes the budget; the others use it (a newer copy of this
-- code updates it in place). Quick replies someone is waiting on go first and always have a few messages kept
-- for them; long syncs take turns, the one that has waited longest going next.
local function sharedPace()
  local P=_G.GuildAddonsSendPace
  if type(P)=='table' and (P.v or 0)>=2 then return P end
  P=type(P)=='table' and P or {}
  P.v=2; P.max=9; P.rate=0.95; P.keep=3
  P.budget=math.min(P.max,P.budget or P.max); P.want=P.want or {}
  local function refill()
    local t=GetTime()
    if P.at then P.budget=math.min(P.max,P.budget+math.max(0,t-P.at)*P.rate) end
    P.at=t
    return t
  end
  -- who: the addon (or channel) asking. urgent: a short reply someone is waiting for. True means send it now.
  function P.take(who,urgent)
    local t=refill()
    if urgent then
      if P.budget<1 then return false end
      P.budget=P.budget-1
      return true
    end
    local mine=P.want[who]
    if not mine or t-mine.seen>1 then mine={since=t}; P.want[who]=mine end
    mine.seen=t
    if P.budget<1+P.keep then return false end
    for other,w in pairs(P.want) do
      if other~=who and t-w.seen<=1 and w.since<mine.since then return false end
    end
    P.budget=P.budget-1
    P.want[who]=nil
    return true
  end
  -- The game said "too fast" anyway: everyone waits for the budget to refill.
  function P.hold() refill(); P.budget=0 end
  _G.GuildAddonsSendPace=P
  return P
end
GF.pace=sharedPace()
-- Blizzard gives each channel a burst of 10 messages, refilling at 1 per second. Each channel here keeps a
-- slightly smaller allowance (8, refilling at 0.9 per second) and only sends while it has some left, within the
-- shared budget above. Check-ins, requests and version notices count as quick replies there.
GF.channels={{prefix=PREFIX,queue=GF.profQueue,allowance=8,urgent=true},{prefix=RECIPE_PREFIX,queue=recipeQueue,allowance=8},
  {prefix=LEGACY_PREFIX,queue=GF.legacyQueue,allowance=8,urgent=true}}
GF.fullSentAt,GF.listTail={},{}
function GF.drainChannel(channel,elapsed,canSend)
  channel.allowance=math.min(8,channel.allowance+elapsed*0.9)
  local queue=channel.queue
  while canSend and #queue>0 and channel.allowance>=1 and GF.pace.take(channel.prefix,channel.urgent) do
    local payload=queue[1]
    local ok,throttled=GF.rawSend(channel.prefix,payload)
    if ok then
      table.remove(queue,1); channel.allowance=channel.allowance-1; channel.failures=0
      if channel.prefix==RECIPE_PREFIX then
        recipeSent=recipeSent+1
        -- The last part of a recipe list went out: remember when (see queueRecipes).
        local prof=GF.listTail[payload]
        if prof then GF.listTail[payload]=nil; GF.fullSentAt[prof]=now() end
      else sent=sent+1 end
    else
      if throttled then
        channel.allowance=0; GF.pace.hold()
      else
        -- A message that keeps failing for another reason is dropped so it can't stall the queue.
        channel.failures=(channel.failures or 0)+1
        if channel.failures>=5 then table.remove(queue,1); channel.failures=0; droppedMessages=droppedMessages+1 end
        channel.allowance=channel.allowance-1
      end
      return
    end
  end
end
function GF.queuedCount() return #GF.profQueue+#recipeQueue+#GF.legacyQueue end
-- Recipes are saved and shared by ID: the recipe's spell ("3915"), the same in every language, or, when the
-- game gives no spell, the item it makes ("i2996"). Names come from the game when shown, in your language.
-- Guild messages carry numbers in base 36 (0-9, a-z) to fit more into each one: recipe 3915 goes out as "30r",
-- item recipe i2996 as "@2b8", and Tailoring as its skill line 197, "5h".
local B36='0123456789abcdefghijklmnopqrstuvwxyz'
function GF.enc(n)
  n=math.floor(tonumber(n) or 0)
  if n<=0 then return '0' end
  local out=''
  while n>0 do
    local d=n%36
    out=B36:sub(d+1,d+1)..out
    n=(n-d)/36
  end
  return out
end
function GF.dec(s)
  if type(s)~='string' or s=='' or #s>9 or s:find('[^0-9a-z]') then return nil end
  return tonumber(s,36)
end
function GF.encTok(tok)
  local item=tok:match('^i(%d+)$')
  if item then return '@'..GF.enc(item) end
  return GF.enc(tok)
end
function GF.decTok(w)
  if type(w)~='string' then return nil end
  local item=w:sub(1,1)=='@'
  local n=GF.dec(item and w:sub(2) or w)
  if not n or n<=0 then return nil end
  return (item and 'i' or '')..tostring(n)
end
function GF.encProf(prof) local id=GF.SKILL_ID[prof]; return id and GF.enc(id) end
function GF.decProf(w) local id=GF.dec(w); return id and GF.SKILL_LINES[id] end
-- A recipe's ID from what a profession window or trainer gives: its spell, else the enchant or item it makes.
function GF.recipeToken(spell,link)
  spell=tonumber(spell)
  if spell and spell>0 then return tostring(spell) end
  local kind,id=(type(link)=='string' and link or ''):match('^([ie])(%d+)$')
  if kind=='e' then return id end
  if kind=='i' then return link end
end
-- What a recipe ID makes when nothing else says: the item it names, or the enchant of its spell.
function GF.tokenLink(tok) return tok:match('^i%d+$') and tok or ('e'..tok) end
-- A recipe ID's name in this client's language: its spell's name, or the name of the item it makes. Item names
-- load in the background, so there may be none yet (GET_ITEM_INFO_RECEIVED redraws the window when they come).
GF.nameCache={}
function GF.lookupName(tok)
  if type(tok)~='string' then return nil end
  if GF.nameCache[tok] then return GF.nameCache[tok] end
  local item=tok:match('^i(%d+)$')
  local name
  if item then
    if GetItemInfo then name=GetItemInfo(tonumber(item)) end
  elseif tok:match('^%d+$') then
    name=GF.spellName(tonumber(tok))
  end
  if type(name)~='string' or isSecret(name) or name=='' then
    if item then GF.namesPending=true end
    return nil
  end
  GF.nameCache[tok]=name
  return name
end
function GF.recipeName(prof,tok)
  local name=GF.lookupName(tok)
  if name then return name end
  local item=type(tok)=='string' and tok:match('^i(%d+)$')
  return item and T('Item {1}',item) or T('Recipe {1}',tostring(tok))
end
-- Whether we hold a recipe's reagents: from your own scan, a guildmate's answer, or Forever's profession window.
-- A trainer recipe alone doesn't count: Classic trainers don't list reagents by item.
function GF.hasDetails(info)
  if type(info)~='table' then return false end
  return (info.got or not info.remote or (type(info.reagents)=='table' and #info.reagents>0)) and true or false
end

-- Recipe data goes out on RECIPE_PREFIX:
--   L|who|prof|count|id,id,...       a recipe list, continued by M|who|prof|id,id,... until count IDs arrived
--   U|who|prof|old~new~+id,-id       a change to a list: applied by guildmates holding the old one (same hash),
--                                    pulled whole by everyone else
--   H|asker|prof|owner               pull owner's list
--   N|asker|prof|owner~id,id         ask owner for the reagents of recipes the asker has none for
--   D|owner|prof|id~link~reagents~gray^...  the answer, heard by everyone, so each recipe is asked for once
--   W|who|prof|id~req^...            recipes seen at trainers, for Not known in guild
--   C|who|stamp|id~prof~seconds^...  cooldowns, all of them; a new stamp starts a new set
-- Everything else about a player rides in one check-in message on PREFIX (see GF.summaryPayload).
-- Packs words into messages of at most 250 characters: first..word,word,... then more..word,word,...
-- Nothing goes out for no words unless always is set (an empty cooldown set means something too).
function GF.packList(first,more,words,sep,tail,always)
  local header,chunk=first,nil
  for _,w in ipairs(words) do
    if chunk and #chunk+#sep+#w<=250 then chunk=chunk..sep..w
    else
      if chunk then recipeQueue[#recipeQueue+1]=chunk; header=more end
      chunk=header..w
    end
  end
  if not chunk then
    if not always then return end
    chunk=first
  end
  recipeQueue[#recipeQueue+1]=chunk
  if tail then GF.listTail[chunk]=tail end
end
-- Your recipe list for a profession, whole.
queueRecipes=function(prof,force)
  local mine=db and db[key()]
  local list=mine and mine.recipes and mine.recipes[prof]
  local p=GF.encProf(prof)
  if type(list)~='table' or #list==0 or not p then return end
  local head,more='L|'..key()..'|'..p..'|','M|'..key()..'|'..p..'|'
  if force then
    -- A newer list replaces one still waiting to go out.
    for i=#recipeQueue,1,-1 do
      local q=recipeQueue[i]
      if q:sub(1,#head)==head or q:sub(1,#more)==more then GF.listTail[q]=nil; table.remove(recipeQueue,i) end
    end
  else
    -- Several guildmates may pull the same list at once: one broadcast serves them all, and a pull that crossed
    -- one (sent while it was still on its way) is answered by it.
    if fullQueuedAt[prof] and now()-fullQueuedAt[prof]<30 then return end
    if GF.fullSentAt[prof] and now()-GF.fullSentAt[prof]<20 then return end
    for _,q in ipairs(recipeQueue) do if q:sub(1,#head)==head then return end end
  end
  fullQueuedAt[prof]=now()
  local words={}
  for i,t in ipairs(list) do words[i]=GF.encTok(t) end
  GF.packList(head..GF.enc(#list)..'|',more,words,',',prof)
end
-- Your list changed: send just the difference when it fits in one message, else the whole list.
function GF.shareChange(prof,old,new)
  local p=GF.encProf(prof)
  if not p then return end
  if type(old)=='table' and #old>0 then
    local was,is={},{}
    for _,t in ipairs(old) do was[t]=true end
    for _,t in ipairs(new) do is[t]=true end
    local changes={}
    for _,t in ipairs(new) do if not was[t] then changes[#changes+1]='+'..GF.encTok(t) end end
    for _,t in ipairs(old) do if not is[t] then changes[#changes+1]='-'..GF.encTok(t) end end
    if #changes==0 then return end
    local msg='U|'..key()..'|'..p..'|'..GF.enc(listHash(old))..'~'..GF.enc(listHash(new))..'~'..table.concat(changes,',')
    if #msg<=250 then recipeQueue[#recipeQueue+1]=msg; return end
  end
  queueRecipes(prof,true)
end
function GF.shareAllRecipes(force)
  local mine=db and db[key()]
  for prof in pairs(mine and mine.recipes or {}) do if craftable[prof] then queueRecipes(prof,force) end end
end
-- A guildmate's list arrived whole (or a change applied): save it, then ask for reagents we don't have.
function GF.storeTokens(who,prof,tokens)
  table.sort(tokens)
  local record=db[who] or {professions={},recipes={},cooldowns={},updated=now()}
  record.recipes=record.recipes or {}
  GF.recipeNews(who,prof,record.recipes[prof],tokens)
  record.recipes[prof]=tokens
  -- A pull for this list still waiting in our queue is answered now; sending it would start another broadcast.
  local pull='H|'..key()..'|'..GF.encProf(prof)..'|'..who
  for i=#recipeQueue,1,-1 do if recipeQueue[i]==pull then table.remove(recipeQueue,i) end end
  db[who]=record
  recipeReceived=recipeReceived+1
  GF.needDetails(who,prof,tokens)
  requestUpdate()
end
function GF.addTokens(pending,text)
  for w in (text or ''):gmatch('[^,]+') do
    local t=GF.decTok(w)
    -- A dropped message can splice two broadcasts together; repeats make the list unreliable, so skip them.
    if t and not pending.seen[t] and #pending.items<pending.expected then
      pending.seen[t]=true
      pending.items[#pending.items+1]=t
    end
  end
end
function GF.pullList(owner,prof)
  recipeQueue[#recipeQueue+1]='H|'..key()..'|'..GF.encProf(prof)..'|'..owner
end
-- U: applied when we hold exactly their old list, else we pull it all.
function GF.applyChange(who,prof,extra)
  local old,new,changes=(extra or ''):match('^(%w+)~(%w+)~(.*)$')
  old,new=GF.dec(old),GF.dec(new)
  if not old or not new then return end
  local record=db[who]
  local list=record and record.recipes and record.recipes[prof]
  local tokens
  if type(list)=='table' and listHash(list)==old then
    local set={}
    for _,t in ipairs(list) do set[t]=true end
    for sign,w in changes:gmatch('([%+%-])([^,]+)') do
      local t=GF.decTok(w)
      if t then set[t]=(sign=='+') or nil end
    end
    tokens={}
    for t in pairs(set) do tokens[#tokens+1]=t end
    table.sort(tokens)
    if listHash(tokens)~=new then tokens=nil end
  end
  if tokens then GF.storeTokens(who,prof,tokens)
  elseif not GF.recentlyAsked(who..'|'..prof,60) then GF.pullList(who,prof) end
end

-- Reagents on request. After a list arrives, recipes with no reagents here are asked for after a short random
-- wait, from their owner. Everyone hears the question and the answer, so a recipe the guild is missing is asked
-- for once and answered once, however many guildmates need it.
GF.needs,GF.askedAt,GF.detailSentAt,GF.answers={},{},{},{}
function GF.needDetails(owner,prof,tokens)
  local infos=recipeInfo and recipeInfo[prof] or {}
  local t=now()
  local n=GF.needs[prof]
  for _,tok in ipairs(tokens) do
    local asked=GF.askedAt[prof..'|'..tok]
    if not GF.hasDetails(infos[tok]) and not (asked and t-asked<60) and not (n and n.tokens[tok]) then
      if not n then n={tokens={},due=t+1+math.random(0,2)}; GF.needs[prof]=n end
      n.tokens[tok]=owner
    end
  end
end
function GF.flushNeeds()
  local t=now()
  -- Questions that came in parts (or from two guildmates) within a second get one packed answer.
  for prof,a in pairs(GF.answers) do
    if t>=a.due then
      GF.answers[prof]=nil
      local toks={}
      for tok in pairs(a.tokens) do toks[#toks+1]=tok end
      table.sort(toks)
      GF.sendDetails(prof,toks)
    end
  end
  for prof,n in pairs(GF.needs) do
    if t>=n.due then
      GF.needs[prof]=nil
      local byOwner,infos={},recipeInfo and recipeInfo[prof] or {}
      for tok,owner in pairs(n.tokens) do
        if not GF.hasDetails(infos[tok]) then
          GF.askedAt[prof..'|'..tok]=t
          byOwner[owner]=byOwner[owner] or {}
          table.insert(byOwner[owner],GF.encTok(tok))
        end
      end
      for owner,words in pairs(byOwner) do
        table.sort(words)
        local head='N|'..key()..'|'..GF.encProf(prof)..'|'..owner..'~'
        GF.packList(head,head,words,',')
      end
    end
  end
end
-- Someone asked for reagents: the answer reaches us too, so don't ask for those ourselves. The owner answers.
function GF.heardNeed(prof,extra)
  local owner,list=(extra or ''):match('^(.-)~(.*)$')
  if not owner then return end
  local toks,t,n={},now(),GF.needs[prof]
  for w in list:gmatch('[^,]+') do
    local tok=GF.decTok(w)
    if tok then
      toks[#toks+1]=tok
      GF.askedAt[prof..'|'..tok]=t
      if n then n.tokens[tok]=nil end
    end
  end
  if owner==key() then
    local a=GF.answers[prof]
    if not a then a={tokens={},due=t+1}; GF.answers[prof]=a end
    for _,tok in ipairs(toks) do a.tokens[tok]=true end
  end
end
function GF.sendDetails(prof,toks)
  local entries={}
  for _,tok in ipairs(toks) do
    local k=prof..'|'..tok
    -- Two guildmates may ask at once: one answer serves both.
    if not (GF.detailSentAt[k] and now()-GF.detailSentAt[k]<30) then
      local e=GF.detailEntry(prof,tok)
      if e then GF.detailSentAt[k]=now(); entries[#entries+1]=e end
    end
  end
  local head='D|'..key()..'|'..GF.encProf(prof)..'|'
  GF.packList(head,head,entries,'^')
end
-- One recipe's reagents as sent: id~link~itemID:count,...~gray. The link is "=" when the ID already says what it
-- makes (its own enchant, or the item it's named by), "@item" or "!spell" otherwise, or empty when unknown.
function GF.detailEntry(prof,tok)
  local info=recipeInfo and recipeInfo[prof] and recipeInfo[prof][tok]
  if not GF.hasDetails(info) then return nil end
  local link=''
  local kind,id=(info.link or ''):match('^([ie])(%d+)$')
  if info.link and info.link==GF.tokenLink(tok) then link='='
  elseif kind=='i' then link='@'..GF.enc(id)
  elseif kind=='e' then link='!'..GF.enc(id) end
  local parts={}
  for _,r in ipairs(info.reagents or {}) do
    if r.id then parts[#parts+1]=GF.enc(r.id)..':'..GF.enc(r.n or 1) end
  end
  return GF.encTok(tok)..'~'..link..'~'..table.concat(parts,',')..(info.gray and ('~'..GF.enc(info.gray)) or '')
end
function GF.decLink(w,tok)
  if w=='=' then return GF.tokenLink(tok) end
  local n=GF.dec(w:sub(2))
  if not n then return nil end
  local mark=w:sub(1,1)
  if mark=='@' then return 'i'..tostring(n) elseif mark=='!' then return 'e'..tostring(n) end
end
function GF.applyDetail(prof,entry)
  local w,linkW,reagentText,gray=entry:match('^([^~]+)~([^~]*)~([^~]*)~?(%w*)$')
  local tok=w and GF.decTok(w)
  if not tok then return end
  recipeInfo[prof]=recipeInfo[prof] or {}
  local old=recipeInfo[prof][tok]
  -- Your own scan is just as current and carries the icon: keep it.
  if old and not old.remote then return end
  local reagents={}
  for id,n in reagentText:gmatch('(%w+):(%w+)') do
    id,n=GF.dec(id),GF.dec(n)
    if id and n and #reagents<12 then reagents[#reagents+1]={id=id,n=n} end
  end
  recipeInfo[prof][tok]={link=GF.decLink(linkW,tok),reagents=reagents,remote=true,got=true,gray=GF.dec(gray),
    req=old and old.req,source=old and old.source,icon=old and old.icon}
  local n=GF.needs[prof]
  if n then n.tokens[tok]=nil end
  requestUpdate()
end

-- Recipes seen at trainers, shared for Not known in guild. Unlearned recipes from your own profession window
-- (Forever) only show for you.
function GF.catalogList(prof)
  local list={}
  for tok,info in pairs(recipeInfo and recipeInfo[prof] or {}) do
    if type(info)=='table' and info.source=='Trainer' then list[#list+1]=tok end
  end
  table.sort(list)
  return list
end
local catalogQueuedAt={}
function GF.queueCatalog(prof)
  if catalogQueuedAt[prof] and now()-catalogQueuedAt[prof]<30 then return end
  catalogQueuedAt[prof]=now()
  local entries={}
  for _,tok in ipairs(GF.catalogList(prof)) do
    local req=recipeInfo[prof][tok].req
    entries[#entries+1]=GF.encTok(tok)..(req and ('~'..GF.enc(req)) or '')
  end
  local head='W|'..key()..'|'..GF.encProf(prof)..'|'
  GF.packList(head,head,entries,'^')
end
function GF.applyCatalog(prof,entry)
  local w,req=entry:match('^([^~]+)~?(%w*)$')
  local tok=w and GF.decTok(w)
  if not tok then return end
  recipeInfo[prof]=recipeInfo[prof] or {}
  local info=recipeInfo[prof][tok]
  if not info then
    recipeInfo[prof][tok]={link=GF.tokenLink(tok),reagents={},remote=true,source='Trainer',req=GF.dec(req)}
    requestUpdate()
  elseif info.source~='Trainer' then
    -- A recipe we know of some other way is sold at a trainer too; marking it keeps every catalog the same.
    info.source='Trainer'; info.req=info.req or GF.dec(req)
    requestUpdate()
  end
  GF.fillTrainerItem(prof,tok)
end
-- A Forever guildmate's trainer names its recipes by spell, so they arrive without the item they make (the
-- trainer list carries IDs only). Forever can look the item up itself, which gives the recipe the item's
-- icon, quality color and tooltip. An empty answer (the game not ready yet) is tried again later: when a
-- profession window opens, and after login. Recipes that make no item (enchants) keep their spell link.
function GF.fillTrainerItem(prof,tok)
  local info=recipeInfo and recipeInfo[prof] and recipeInfo[prof][tok]
  if type(info)~='table' or info.source~='Trainer' or info.itemChecked or info.link~=('e'..tostring(tok)) then return false end
  local get=C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic
  if type(get)~='function' then return false end
  local ok,schematic=pcall(get,tonumber(tok),false)
  if not ok or type(schematic)~='table' then return false end
  info.itemChecked=true
  local item=schematic.outputItemID
  item=not isSecret(item) and tonumber(item)
  if not item or item<=0 then return false end
  info.link='i'..item
  requestUpdate()
  return true
end
function GF.fillTrainerItems()
  for prof,list in pairs(recipeInfo or {}) do
    if type(list)=='table' then for tok in pairs(list) do GF.fillTrainerItem(prof,tok) end end
  end
end

-- Profession cooldowns (Mooncloth, transmutes, Salt Shaker, and anything the trade window reports).
local COOLDOWN_SPELLS={[18560]='Tailoring',[17187]='Alchemy',[11479]='Alchemy',[11480]='Alchemy',
  [17559]='Alchemy',[17560]='Alchemy',[17561]='Alchemy',[17562]='Alchemy',[17563]='Alchemy',[17564]='Alchemy',[17565]='Alchemy',[17566]='Alchemy'}
local COOLDOWN_ITEMS={[15846]='Leatherworking'}
GF.TRANSMUTE_SPELL=17187
-- A cooldown's ID: its recipe's ("18560" for Mooncloth, "i15846" for the Salt Shaker), or "t" for the
-- transmutes, which share one timer.
function GF.cooldownKey(prof,tok)
  local id=tonumber(tok)
  if id and COOLDOWN_SPELLS[id]=='Alchemy' then return 't' end
  return tok
end
-- "Transmute" in this client's language: what comes before the colon in "Transmute: Arcanite".
function GF.transmuteWord()
  local n=GF.spellName(GF.TRANSMUTE_SPELL)
  return type(n)=='string' and not isSecret(n) and n:match('^(.-)%s*:') or 'Transmute'
end
function GF.cooldownLabel(k)
  if k=='t' then return GF.transmuteWord() end
  return GF.recipeName(nil,k)
end
function GF.remainingFrom(start,duration)
  if isSecret(start) or isSecret(duration) then return nil end
  start,duration=tonumber(start),tonumber(duration)
  if not start or not duration or start==0 or duration<=1.5 then return 0 end
  -- A long cooldown that started before the computer last booted reports its start about 49.7 days
  -- (2^32 milliseconds) in the future.
  if start>GetTime() then start=start-2^32/1000 end
  return math.max(0,start+duration-GetTime())
end
-- Returns true when the stored ready time moved by more than a minute.
local function setMyCooldown(k,prof,remaining)
  local mine=db and db[key()]
  if not mine or not k or remaining==nil then return false end
  mine.cooldowns=mine.cooldowns or {}
  local readyAt=remaining>0 and (now()+math.floor(remaining)) or 0
  local old=mine.cooldowns[k]
  -- Profession cooldowns never end early: a "ready" reading with more than a minute still to go is a
  -- misreading (a transmute recipe or spell check that reports no cooldown), not the timer ending.
  -- (A saved time over a week out is the 49.7-day misreading above, not a real cooldown.)
  local left=old and (old.readyAt or 0)-now() or 0
  if readyAt==0 and left>60 and left<7*86400 then return false end
  mine.cooldowns[k]={prof=prof,readyAt=readyAt,updated=now()}
  local changed=not old or math.abs((old.readyAt or 0)-readyAt)>60
  -- Check-ins carry this stamp so guildmates only ask for cooldowns after a change.
  if changed then mine.cdStamp=now(); requestUpdate() end
  return changed
end
local function checkCooldowns()
  if not db then return false end
  local changed=false
  -- Every transmute writes the one transmute timer: the longest one counts, or a transmute that reads
  -- as ready would hide Arcanite's 48 hours.
  local longest={}
  for id,prof in pairs(COOLDOWN_SPELLS) do
    if GF.knowsSpell(id) then
      local k,left=GF.cooldownKey(prof,tostring(id)),GF.remainingFrom(GF.spellCooldown(id))
      if left and (not longest[k] or left>longest[k].left) then longest[k]={prof=prof,left=left} end
    end
  end
  for k,cd in pairs(longest) do
    if setMyCooldown(k,cd.prof,cd.left) then changed=true end
  end
  for id,prof in pairs(COOLDOWN_ITEMS) do
    if (GetItemCount and GetItemCount(id) or 0)>0 then
      if setMyCooldown('i'..id,prof,GF.remainingFrom(GF.itemCooldown(id))) then changed=true end
    end
  end
  return changed
end
-- All of your cooldowns at once ("*" stands for the transmute timer).
local function queueCooldowns()
  local mine=db and db[key()]
  if not mine then return end
  local entries={}
  for k,cd in pairs(mine.cooldowns or {}) do
    local p=type(cd)=='table' and craftable[cd.prof] and GF.encProf(cd.prof)
    if p then
      entries[#entries+1]=(k=='t' and '*' or GF.encTok(k))..'~'..p..'~'..GF.enc(math.max(0,math.floor((cd.readyAt or 0)-now())))
    end
  end
  table.sort(entries)
  local head='C|'..key()..'|'..GF.enc(mine.cdStamp or 0)..'|'
  GF.packList(head,head,entries,'^',nil,true)
end
function GF.receiveCooldowns(who,rest)
  local stampW,list=(rest or ''):match('^(%w+)|?(.*)$')
  local stamp=GF.dec(stampW)
  if not stamp then return end
  local record=db[who] or {professions={},recipes={}}
  if record.cdSet~=stamp or type(record.cooldowns)~='table' then record.cooldowns={}; record.cdSet=stamp end
  for entry in list:gmatch('[^%^]+') do
    local w,p,left=entry:match('^([^~]+)~(%w+)~(%w+)$')
    local k=w=='*' and 't' or GF.decTok(w)
    local prof=p and GF.decProf(p)
    left=GF.dec(left)
    if k and craftable[prof] and left then
      record.cooldowns[k]={prof=prof,readyAt=left>0 and (now()+left) or 0,updated=now()}
    end
  end
  db[who]=record
  requestUpdate()
end

-- Check-in: one message per player with their version, professions, and fingerprints of everything else, so
-- guildmates only ask for what changed.
-- S|who|version;p<skill>:<rank>:<max>,...;c<cooldown stamp>;q<requests hash>;k<trainer list hash>;r<skill>:<count>:<hash>...
function GF.professionHash(list)
  local parts={}
  for _,p in ipairs(type(list)=='table' and list or {}) do
    parts[#parts+1]=tostring(p.name)..':'..tostring(p.rank)..':'..tostring(p.max)
  end
  table.sort(parts)
  return listHash(parts)
end
function GF.catalogHash()
  local all={}
  for prof in pairs(craftable) do
    for _,tok in ipairs(GF.catalogList(prof)) do all[#all+1]=prof..'|'..tok end
  end
  table.sort(all)
  return #all>0 and listHash(all) or 0
end
function GF.summaryPayload()
  local mine=db and db[key()]
  if not mine then return nil end
  local profs={}
  for _,p in ipairs(mine.professions or {}) do
    local id=GF.encProf(p.name)
    if id then profs[#profs+1]=id..':'..GF.enc(p.rank)..':'..GF.enc(p.max) end
  end
  local parts={VERSION,'p'..table.concat(profs,','),'c'..GF.enc(mine.cdStamp or 0),'q'..GF.enc(GF.requestHash(key()))}
  local catalog=GF.catalogHash()
  if catalog>0 then parts[#parts+1]='k'..GF.enc(catalog) end
  for _,prof in ipairs(professions) do
    local list=mine.recipes and mine.recipes[prof]
    if craftable[prof] and type(list)=='table' and #list>0 then
      parts[#parts+1]='r'..GF.encProf(prof)..':'..GF.enc(#list)..':'..GF.enc(listHash(list))
    end
  end
  return 'S|'..key()..'|'..table.concat(parts,';')
end
local function sendSummary()
  local payload=GF.summaryPayload()
  if payload and #payload<=250 then addonSend(payload) end
end
function GF.recentlyAsked(askKey,seconds)
  if pullRequestedAt[askKey] and now()-pullRequestedAt[askKey]<seconds then return true end
  pullRequestedAt[askKey]=now()
  return false
end
-- "1.2.2" as numbers; nil for dev and test builds, which never prompt or count as newer.
function GF.versionParts(v)
  if type(v)~='string' or isSecret(v) then return nil end
  local a,b,c,rest=v:match('^v?(%d+)%.(%d+)%.?(%d*)(.*)$')
  if not a or rest~='' then return nil end
  return {tonumber(a),tonumber(b),tonumber(c) or 0}
end
function GF.isNewer(v,than)
  local a,b=GF.versionParts(v),GF.versionParts(than)
  if not a or not b then return false end
  for i=1,3 do if a[i]~=b[i] then return a[i]>b[i] end end
  return false
end
-- A guildmate's version; a newer one than ours is mentioned once per session and shown in the window's footer.
function GF.noteVersion(who,version)
  addonVersions[nameId(who)]=version
  if not GF.isNewer(version,VERSION) or (GF.newestVersion and not GF.isNewer(version,GF.newestVersion)) then return end
  GF.newestVersion=version
  if not GF.updateNoticeShown then
    GF.updateNoticeShown=true
    log(T('GuildForge {1} is out ({2} has it). You have {3}: update from CurseForge or your addon manager.',version,displayName(who),VERSION),true)
  end
  requestUpdate()
end
-- A guildmate checked in: take their professions, and ask only for what differs from what we saved.
handleSummary=function(who,extra)
  local parts={}
  for part in (extra or ''):gmatch('[^;]+') do parts[#parts+1]=part end
  local version=parts[1]
  if not version then return end
  GF.noteVersion(who,version)
  local record=db[who]
  local profs,lists,wants,sawProfs={},{},'',false
  for i=2,#parts do
    local kind,value=parts[i]:sub(1,1),parts[i]:sub(2)
    if kind=='p' then
      sawProfs=true
      for entry in value:gmatch('[^,]+') do
        local id,rank,maximum=entry:match('^(%w+):(%w+):(%w+)$')
        local prof=id and GF.decProf(id)
        rank,maximum=GF.dec(rank),GF.dec(maximum)
        if prof and rank and maximum and #profs<16 then profs[#profs+1]={name=prof,rank=rank,max=maximum} end
      end
    elseif kind=='r' then
      local id,count,hash=value:match('^(%w+):(%w+):(%w+)$')
      local prof=id and GF.decProf(id)
      count,hash=GF.dec(count),GF.dec(hash)
      if craftable[prof] and count and hash then lists[prof]={count=count,hash=hash} end
    elseif kind=='c' then
      local stamp=GF.dec(value)
      if stamp and stamp>0 and cdStampSeen[who]~=stamp then cdStampSeen[who]=stamp; wants=wants..'c' end
    elseif kind=='k' then
      -- Trainer lists merge as a union: pull theirs when it differs; they pull ours from our own check-in.
      -- At most every 10 minutes per guildmate, in case the two never quite match.
      local hash=GF.dec(value)
      if hash and hash>0 and hash~=GF.catalogHash() and not GF.recentlyAsked('k|'..who,600) then wants=wants..'k' end
    elseif kind=='q' then
      -- Their open requests: none left means drop ours; otherwise ask for the list when it differs.
      local hash=GF.dec(value)
      local board=GF.requestBoard()
      if hash==0 then if board and board[who] then board[who]=nil; requestUpdate() end
      elseif hash and hash~=GF.requestHash(who) then wants=wants..'q' end
    end
  end
  if sawProfs then
    table.sort(profs,function(a,b) return a.name<b.name end)
    if not record or GF.professionHash(record.professions)~=GF.professionHash(profs) then
      record=record or {recipes={},cooldowns={}}
      GF.skillNews(who,record.professions,profs)
      record.professions=profs
      db[who]=record
      received=received+1
      requestUpdate()
    end
  end
  if record then record.updated=now() end
  for prof,l in pairs(lists) do
    local known=record and record.recipes and record.recipes[prof]
    local current=type(known)=='table' and #known==l.count and listHash(known)==l.hash
    -- While their list is arriving the check-in may be newer than what we have; that broadcast answers it.
    local pending=recipePending[who..'|'..prof]
    local arriving=pending and now()-pending.at<30
    if current then
      -- Reagents that never arrived (the owner went offline, a message was lost) are asked for again.
      if not GF.recentlyAsked('N|'..who..'|'..prof,300) then GF.needDetails(who,prof,known) end
    elseif not arriving and not GF.recentlyAsked(who..'|'..prof,60) then
      GF.pullList(who,prof)
    end
  end
  -- A check-in names every recipe list they have, so one it leaves out is gone.
  if record and record.recipes then
    for prof in pairs(record.recipes) do
      if not lists[prof] then record.recipes[prof]=nil; requestUpdate() end
    end
  end
  if wants~='' and not GF.recentlyAsked('A|'..who..'|'..wants,60) then
    addonSend('A|'..key()..'|'..who..'~'..wants)
  end
end
local cooldownsAskedAt=0
-- A guildmate asked us for cooldowns (c), our trainer list (k) or our requests (q).
handleAsk=function(extra)
  local target,wants=(extra or ''):match('^(.-)~(%a*)$')
  if target~=key() then return end
  if wants:find('c',1,true) and now()-cooldownsAskedAt>=30 then cooldownsAskedAt=now(); queueCooldowns() end
  if wants:find('k',1,true) then for prof in pairs(craftable) do GF.queueCatalog(prof) end end
  if wants:find('q',1,true) and not GF.recentlyAsked('q-sent',20) then GF.queueMyRequests() end
end
function GF.receiveRecipe(msg,sender)
  if type(msg)~='string' then return end
  local action,who,rest=msg:match('^(%a)|([^|]+)|(.*)$')
  if not action or who==key() or not senderMatches(sender,who) then return end
  if action=='C' then GF.receiveCooldowns(who,rest); return end
  local profW,extra=rest:match('^([^|]+)|?(.*)$')
  local prof=profW and GF.decProf(profW)
  if not craftable[prof] then return end
  local pendingKey=who..'|'..prof
  if action=='L' then
    local count,list=extra:match('^(%w+)|?(.*)$')
    count=GF.dec(count)
    if not count or count>500 then return end
    recipePending[pendingKey]={items={},seen={},expected=count,at=now()}
    extra=list
    action='M'
  end
  if action=='M' then
    local pending=recipePending[pendingKey]
    if not pending then return end
    GF.addTokens(pending,extra)
    if #pending.items==pending.expected then
      recipePending[pendingKey]=nil
      GF.storeTokens(who,prof,pending.items)
    end
  elseif action=='U' then GF.applyChange(who,prof,extra)
  elseif action=='H' then if extra==key() then queueRecipes(prof,false) end
  elseif action=='N' then GF.heardNeed(prof,extra)
  elseif action=='D' then for entry in extra:gmatch('[^%^]+') do GF.applyDetail(prof,entry) end
  elseif action=='W' then for entry in extra:gmatch('[^%^]+') do GF.applyCatalog(prof,entry) end
  end
end
local function announce(force)
  if not (IsInGuild and IsInGuild()) then return end
  local t=now()
  -- Skill-ups can fire in bursts: wait out the 15 seconds, then send, instead of skipping the change.
  if not force and t-lastBroadcast<15 then GF.announceDue=lastBroadcast+15; return end
  GF.announceDue=nil
  save()
  sendSummary()
  lastBroadcast=t
end
-- Check-ins, asks and requests (PREFIX). Roll calls and version probes (V) are read in the event handler.
function GF.parseMessage(message,sender)
  if type(message)~='string' then return end
  local action,who,extra=message:match('^([^|]+)|([^|]+)|?(.*)$')
  if not action or not who or who==key() then return end
  if not senderMatches(sender,who) then return end
  if action=='S' then handleSummary(who,extra)
  elseif action=='A' then handleAsk(extra)
  elseif action=='Q' or action=='Z' or action=='X' or action=='Y' then GF.receiveRequest(action,who,extra) end
end
-- 1.3.x and older can't read 1.4.0's messages. Their version notices (V on the old channel) still count, so they
-- show as online with an older GuildForge, and they hear about this version when they log in or sync. Ours carry
-- a "n" (new) flag, which older versions ignore, so 1.4.0 clients don't answer each other there.
function GF.legacyHello()
  if GF.legacyHelloAt and now()-GF.legacyHelloAt<60 then return end
  GF.legacyHelloAt=now()
  if IsInGuild and IsInGuild() then GF.legacyQueue[#GF.legacyQueue+1]='V|'..key()..'|'..VERSION..'|n' end
end
function GF.heardLegacy(msg,sender)
  local who,version,flag=msg:match('^V|([^|]+)|?([^|]*)|?(.*)$')
  if not who or flag=='n' or who==key() or not senderMatches(sender,who) then return end
  GF.note('got from '..GF.plainText(sender)..' (older GuildForge): '..msg)
  GF.noteVersion(who,version)
  GF.markSeen(who)
  GF.legacyHello()
end
local function linkCode(link)
  if type(link)~='string' then return nil end
  local id=link:match('item:(%d+)')
  if id then return 'i'..id end
  id=link:match('enchant:(%d+)') or link:match('spell:(%d+)')
  if id then return 'e'..id end
end
local function itemId(link)
  return type(link)=='string' and tonumber(link:match('item:(%d+)')) or nil
end
-- Your own recipe as its profession window shows it. A trainer's skill requirement seen earlier is kept.
local function storeInfo(prof,tok,link,icon,reagents,gray)
  recipeInfo[prof]=recipeInfo[prof] or {}
  local old=recipeInfo[prof][tok]
  recipeInfo[prof][tok]={link=link,icon=icon,reagents=reagents,gray=gray,req=old and old.req,
    source=old and old.source=='Trainer' and 'Trainer' or nil}
end
-- The spell ID in a recipe link ("enchant:7418" or "spell:7418").
function GF.spellFromLink(link)
  if type(link)~='string' or isSecret(link) then return nil end
  return tonumber(link:match('enchant:(%d+)') or link:match('spell:(%d+)'))
end
-- The skill level a recipe sorts by: where it turns gray (Forever's profession window), else what a trainer asks.
function GF.recipeLevel(info) return info and (info.gray or info.req) or nil end
-- Saves a finished scan (a sorted list of recipe IDs) and shares it when it changed.
GF.filterWarned={}
local function commitScan(prof,recipes,warnFiltered)
  if #recipes==0 then return end
  table.sort(recipes)
  local record=db and db[key()]
  if not record then return end
  record.recipes=record.recipes or {}
  local old=record.recipes[prof]
  -- Filtered windows may show fewer entries; don't erase a larger saved list.
  if old and #recipes<#old then
    -- Every craft rescans the window, so say it in chat once per profession per session; the message log gets each one.
    if warnFiltered then
      local text=T('Your {1} window shows {2} of your {3} saved recipes, so GuildForge kept the saved list. A filter in the profession window (like Have Materials) can hide recipes.',GF.professionLabel(prof),#recipes,#old)
      if GF.filterWarned[prof] then if GF.note then GF.note(text) end
      else GF.filterWarned[prof]=true; log(text) end
    end
    return
  end
  local changed=not old or #old~=#recipes
  if not changed then for i,tok in ipairs(recipes) do if old[i]~=tok then changed=true; break end end end
  if changed then
    GF.recipeNews(key(),prof,old,recipes)
    record.recipes[prof]=recipes
    GF.shareChange(prof,old,recipes)
    log(T(old and 'Scanned {1} {2} recipes; sharing the change with the guild.' or 'Scanned {1} {2} recipes; sharing them with the guild.',#recipes,GF.professionLabel(prof)))
  end
  requestUpdate()
end
-- Records a recipe cooldown seen in the trade window; a recipe that had one and now reports none is ready.
function GF.noteRecipeCooldown(prof,tok,remaining)
  -- Forever reports a few seconds on every recipe right after crafting (the global cooldown); profession
  -- cooldowns run hours or days, so anything under a minute isn't one.
  if remaining and remaining<60 then remaining=0 end
  local k=GF.cooldownKey(prof,tok)
  -- One window scan reads every transmute into the one transmute timer; keep the longest of this scan.
  local scan=GF.cooldownScan
  if not scan or scan.at~=GetTime() then scan={at=GetTime()}; GF.cooldownScan=scan end
  if scan[k] and scan[k]>(remaining or 0) then remaining=scan[k] end
  if remaining then scan[k]=remaining end
  local mine=db and db[key()]
  local tracked=mine and mine.cooldowns and mine.cooldowns[k]
  if (remaining and remaining>0) or tracked then
    if setMyCooldown(k,prof,remaining or 0) then queueCooldowns() end
  end
end
-- A profession window is open: if your skill list missed this profession, learn its name there and re-share.
function GF.noteWindowSkill(prof,rank,maximum)
  rank,maximum=tonumber(rank),tonumber(maximum)
  local mine=db and db[key()]
  local stored=GF.windowSkills()
  local listed=false
  for _,p in ipairs(mine and mine.professions or {}) do if p.name==prof then listed=true end end
  if listed and not stored[prof] then return end
  if GF.learnProfessionName(prof,rank,maximum) then
    stored[prof]=nil
    if not listed then log(T('Your skill list names {1} differently; learned it, now sharing your {1} skill.',GF.professionLabel(prof))) end
  elseif rank and maximum and maximum>0 then
    -- Two unknown skills have the same numbers (a maxed profession matches languages and maxed weapon skills),
    -- so the name can't be learned. The window's own skill is right: share that, updated whenever it opens.
    local s=stored[prof]
    if s and s.rank==rank and s.max==maximum then return end
    stored[prof]={rank=rank,max=maximum,unknown=GF.unknownSkillCount()}
    if not listed then log(T('Your skill list names {1} differently; sharing the skill its window shows.',GF.professionLabel(prof))) end
  else
    return
  end
  -- You had it all along, so it isn't news: count it as known before saving, or it reads as taken up.
  if mine and not listed then
    mine.professions=mine.professions or {}
    mine.professions[#mine.professions+1]={name=prof,rank=rank or 0,max=maximum or 0}
  end
  save(); requestUpdate()
  if not listed then announce(false) end
end
-- A reagent slot's item and count; reagents the game gives no item for are left out.
local function reagentList(count,itemLink,read)
  local reagents={}
  for r=1,count do
    local _,_,n=read(r)
    local id=itemId(itemLink(r))
    if id then reagents[#reagents+1]={id=id,n=tonumber(n) or 1} end
  end
  return reagents
end
function GF.scanTradeSkill()
  if not (GetNumTradeSkills and GetTradeSkillInfo) then return end
  local windowName,windowRank,windowMax
  if GetTradeSkillLine then windowName,windowRank,windowMax=GetTradeSkillLine() end
  local prof=GF.englishProfession(windowName)
  if not craftable[prof] then return end
  GF.noteWindowSkill(prof,windowRank,windowMax)
  local recipes,seen={},{}
  for i=1,GetNumTradeSkills() do
    local name,kind=GetTradeSkillInfo(i)
    if name and kind~='header' then
      local link=linkCode(GetTradeSkillItemLink and GetTradeSkillItemLink(i))
      local tok=GF.recipeToken(GF.spellFromLink(GetTradeSkillRecipeLink and GetTradeSkillRecipeLink(i)),link)
      if tok and not seen[tok] then
        seen[tok]=true; recipes[#recipes+1]=tok
        local reagents=reagentList(GetTradeSkillNumReagents and GetTradeSkillNumReagents(i) or 0,
          function(r) return GetTradeSkillReagentItemLink and GetTradeSkillReagentItemLink(i,r) end,
          function(r) return GetTradeSkillReagentInfo(i,r) end)
        storeInfo(prof,tok,link,GetTradeSkillIcon and GetTradeSkillIcon(i),reagents)
        if GetTradeSkillCooldown then GF.noteRecipeCooldown(prof,tok,tonumber(GetTradeSkillCooldown(i))) end
      end
    end
  end
  commitScan(prof,recipes,true)
end
function GF.scanCraft()
  if not (GetNumCrafts and GetCraftInfo) then return end
  local prof=GF.englishProfession(GetCraftDisplaySkillLine and GetCraftDisplaySkillLine())
  if not craftable[prof] then return end
  local recipes,seen={},{}
  for i=1,GetNumCrafts() do
    local name,_,kind=GetCraftInfo(i)
    if name and kind~='header' then
      local craftLink=GetCraftItemLink and GetCraftItemLink(i)
      local link=linkCode(craftLink)
      local tok=GF.recipeToken(GF.spellFromLink(GetCraftRecipeLink and GetCraftRecipeLink(i)) or GF.spellFromLink(craftLink),link)
      if tok and not seen[tok] then
        seen[tok]=true; recipes[#recipes+1]=tok
        local reagents=reagentList(GetCraftNumReagents and GetCraftNumReagents(i) or 0,
          function(r) return GetCraftReagentItemLink and GetCraftReagentItemLink(i,r) end,
          function(r) return GetCraftReagentInfo(i,r) end)
        storeInfo(prof,tok,link,GetCraftIcon and GetCraftIcon(i),reagents)
      end
    end
  end
  commitScan(prof,recipes,false)
end
-- WoW: Forever uses the modern profession window (C_TradeSkillUI) instead of GetTradeSkillInfo.
function GF.schematicDetails(recipeID)
  local T=C_TradeSkillUI
  local schematic=T.GetRecipeSchematic and T.GetRecipeSchematic(recipeID,false)
  local basicReagent=Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
  local reagents={}
  for _,slot in ipairs(schematic and schematic.reagentSlotSchematics or {}) do
    local first=slot.reagents and slot.reagents[1]
    if first and first.itemID and (not basicReagent or slot.reagentType==basicReagent) then
      reagents[#reagents+1]={id=first.itemID,n=tonumber(slot.quantityRequired) or 1}
    end
  end
  local output=schematic and schematic.outputItemID
  return output and ('i'..output) or ('e'..recipeID),reagents
end
function GF.scanModernTradeSkill()
  local T=C_TradeSkillUI
  if GetTradeSkillInfo or not (T and T.GetAllRecipeIDs and T.GetRecipeInfo) then return end
  -- Skip other players' linked or guild profession windows; only your own recipes are yours to share.
  if (T.IsTradeSkillLinked and T.IsTradeSkillLinked()) or (T.IsTradeSkillGuild and T.IsTradeSkillGuild()) then return end
  local base=T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
  local prof=base and GF.englishProfession(base.professionName,base.professionID)
  if not craftable[prof] then return end
  GF.noteWindowSkill(prof,base.skillLevel,base.maxSkillLevel)
  recipeInfo[prof]=recipeInfo[prof] or {}
  local recipes,seen={},{}
  for _,recipeID in ipairs(T.GetAllRecipeIDs() or {}) do
    local tok=GF.recipeToken(recipeID)
    local info=tok and not seen[tok] and T.GetRecipeInfo(recipeID)
    if info then
      seen[tok]=true
      if info.learned then
        recipes[#recipes+1]=tok
        local link,reagents=GF.schematicDetails(recipeID)
        storeInfo(prof,tok,link,info.icon,reagents,tonumber(info.maxTrivialLevel))
        if T.GetRecipeCooldown then GF.noteRecipeCooldown(prof,tok,tonumber((T.GetRecipeCooldown(recipeID)))) end
      elseif not recipeInfo[prof][tok] or recipeInfo[prof][tok].source=='Not learned' then
        -- Unlearned recipes feed your own "not known in guild" list. Forever doesn't give the skill a recipe
        -- needs, only the skill where it turns gray (maxTrivialLevel), which orders the list nearly the same.
        local link,reagents=GF.schematicDetails(recipeID)
        recipeInfo[prof][tok]={link=link,icon=info.icon,reagents=reagents,remote=true,source='Not learned',gray=tonumber(info.maxTrivialLevel)}
      else
        GF.fillTrainerItem(prof,tok)
      end
    end
  end
  commitScan(prof,recipes,true)
end
-- Trainers list recipes nobody may know yet; catalogue them for the "not known in guild" list.
local RANK_UPGRADES={Apprentice=true,Journeyman=true,Expert=true,Artisan=true,Master=true,Grand=true}
-- Profession rank spells, Apprentice to Artisan (Tailoring, Alchemy, Blacksmithing, Enchanting, Engineering,
-- Leatherworking, Cooking, First Aid, Fishing, Herbalism, Mining, Skinning). Their subtext is the rank's name
-- in the client's language ("Journeyman", "Geselle", "Oficial"), which may only load once the spell is cached.
GF.RANK_TITLES={'Apprentice','Journeyman','Expert','Artisan'}
GF.RANK_SPELLS={{3908,2259,2018,7411,4036,2108,2550,3273,7620,2366,2575,8613},
  {3909,3101,3100,7412,4037,3104,3102,3274,7731,2368,2576,8617},
  {3910,3464,3538,7413,4038,3811,3413,7924,7732,3570,3564,8618},
  {12180,11611,9785,13920,12656,10662,18260,10846,18248,11993,10248,10768}}
GF.rankNames={}
-- A rank's name in the client's language (index 1-4); English until the game reports one.
function GF.localRankTitle(index)
  if GF.rankNames[index] then return GF.rankNames[index] end
  -- Don't ask the game again for a minute after it had no name (trainer scans check every service).
  local t=GetTime and GetTime() or 0
  GF.rankMissAt=GF.rankMissAt or {}
  if GF.rankMissAt[index] and t-GF.rankMissAt[index]<60 then return GF.RANK_TITLES[index] end
  GF.rankMissAt[index]=t
  local fn=(C_Spell and C_Spell.GetSpellSubtext) or GetSpellSubtext
  for _,id in ipairs(fn and GF.RANK_SPELLS[index] or {}) do
    local ok,text=pcall(fn,id)
    if ok and type(text)=='string' and not isSecret(text) and text~='' and not text:find('%d') then
      GF.rankNames[index]=text
      return text
    end
  end
  return GF.RANK_TITLES[index]
end
-- English rank words always count; a translated one only when the game named it (it may come last: "Cocinero oficial").
function GF.isRankWord(word,translatedOnly)
  if type(word)~='string' or word=='' then return false end
  if not translatedOnly and RANK_UPGRADES[word] then return true end
  for i=1,#GF.RANK_TITLES do
    local title=GF.localRankTitle(i)
    if title~=GF.RANK_TITLES[i] and title:lower()==word:lower() then return true end
  end
  return false
end
-- Trainers sell profession ranks as "Tailoring" + "Journeyman", or as "Journeyman Cook"; neither is a recipe.
function GF.isRankUpgrade(name,prof,subText)
  if type(name)~='string' then return false end
  if name==prof or GF.isRankWord(subText) then return true end
  return GF.isRankWord(name:match('^(%S+)%s')) or GF.isRankWord(name:match('%s(%S+)$'),true)
end
-- The spell trainer row i teaches, from Forever's tooltip data, or nil where the client doesn't say (Classic Era's
-- trainer functions give only the name and the item). Secret values count as unknown.
function GF.trainerSpell(i)
  local get=C_TooltipInfo and C_TooltipInfo.GetTrainerService
  if type(get)~='function' then return nil end
  local ok,data=pcall(get,i)
  if not ok or type(data)~='table' or isSecret(data) then return nil end
  local id=data.id
  if isSecret(id) then return nil end
  id=tonumber(id)
  return id and id>0 and id or nil
end
function GF.scanTrainer()
  if not (GetNumTrainerServices and GetTrainerServiceInfo) then return end
  local added=0
  for i=1,GetNumTrainerServices() do
    local name,subText,category=GetTrainerServiceInfo(i)
    -- Classic trainers may not report a skill line; the "Requires: Enchanting (10)" skill names it too.
    local localProf=GetTrainerServiceSkillLine and GetTrainerServiceSkillLine(i)
    local prof=GF.englishProfession(localProf)
    local reqSkill,req
    if GetTrainerServiceSkillReq then reqSkill,req=GetTrainerServiceSkillReq(i) end
    if not craftable[prof] then localProf=reqSkill; prof=GF.englishProfession(reqSkill) end
    -- Rank upgrades are listed under the profession's own name with a rank as the subtext.
    if name and category~='header' and craftable[prof] and name~=localProf and not GF.isRankUpgrade(name,prof,subText) then
      -- By the spell Forever's tooltip names, else by what it makes; one with neither can't be told apart by ID.
      local link=linkCode(GetTrainerServiceItemLink and GetTrainerServiceItemLink(i))
      local tok=GF.recipeToken(GF.trainerSpell(i),link)
      recipeInfo[prof]=recipeInfo[prof] or {}
      local info=tok and recipeInfo[prof][tok]
      if tok and not info then
        -- Classic Era trainers don't list reagents by item; they arrive when a crafter shares the recipe.
        recipeInfo[prof][tok]={link=link,icon=GetTrainerServiceIcon and GetTrainerServiceIcon(i),reagents={},remote=true,source='Trainer',req=tonumber(req)}
        added=added+1
      elseif info and info.source~='Trainer' then
        info.source='Trainer'; info.req=info.req or tonumber(req)
        added=added+1
      end
    end
  end
  if added>0 then log(T('Catalogued {1} trainer recipes; sharing with the guild.',added)); sendSummary(); requestUpdate() end
end
local scanScheduled=false
-- /gf scan: run with a profession window open to see what each scanner reads from it.
function GF.scanReport()
  local function say(s) log(s,true) end
  local function v(fn,...) if not fn then return 'missing' end local ok,a=pcall(fn,...); return ok and GF.safeText(a) or 'error' end
  local found={}
  for _,p in ipairs(scan()) do found[#found+1]=p.name..' '..p.rank end
  say('client language: '..v(GetLocale)..'; professions found: '..(#found>0 and table.concat(found,', ') or 'none'))
  local other={}
  for i=1,(GetNumSkillLines and GetNumSkillLines() or 0) do
    local name,header,_,rank,_,_,maximum=GetSkillLineInfo(i)
    if not header and type(name)=='string' and not isSecret(name) and not GF.englishProfession(name) then
      other[#other+1]=name..' '..tostring(rank)..'/'..tostring(maximum)
    end
  end
  say('other skills (not professions): '..(#other>0 and table.concat(other,', ') or 'none'))
  say('classic window: GetTradeSkillLine='..v(GetTradeSkillLine)..', GetNumTradeSkills='..v(GetNumTradeSkills)
    ..', GetCraftDisplaySkillLine='..v(GetCraftDisplaySkillLine)..', GetNumCrafts='..v(GetNumCrafts))
  local T=C_TradeSkillUI or {}
  local ok,base=pcall(T.GetBaseProfessionInfo or function() end)
  local ok2,child=pcall(T.GetChildProfessionInfo or function() end)
  local ok3,ids=pcall(T.GetAllRecipeIDs or function() end)
  local learned,total,sample=0,0,nil
  if ok3 and type(ids)=='table' then
    for _,id in ipairs(ids) do
      total=total+1
      local info=T.GetRecipeInfo and T.GetRecipeInfo(id)
      if info and info.learned then learned=learned+1 elseif info and not sample then sample=info end
    end
  end
  if sample then say('first unlearned: '..GF.safeText(sample.name)..', turns gray at '..GF.safeText(sample.maxTrivialLevel)) end
  say('modern window: base='..GF.safeText(ok and type(base)=='table' and base.professionName)..', child='..GF.safeText(ok2 and type(child)=='table' and child.professionName)
    ..', recipes='..total..' ('..learned..' learned), linked='..v(T.IsTradeSkillLinked)..', guild='..v(T.IsTradeSkillGuild)..', ready='..v(T.IsTradeSkillReady))
  say('scanner used: '..((GetTradeSkillInfo or not (T.GetAllRecipeIDs and T.GetRecipeInfo)) and 'classic' or 'modern')
    ..'; GuildForge shares: '..table.concat((function() local t={} for k in pairs(craftable) do t[#t+1]=k end table.sort(t) return t end)(),', '))
  scanRecipes()
  local mine=db and db[key()]
  local lists={}
  for prof,list in pairs(mine and mine.recipes or {}) do lists[#lists+1]=prof..' '..#list end
  say('saved for you after scanning: '..(#lists>0 and table.concat(lists,', ') or 'none'))
end
scanRecipes=function()
  scanScheduled=false
  GF.scanTradeSkill()
  GF.scanCraft()
  GF.scanModernTradeSkill()
end
-- Sync asks for check-ins; guildmates pull only the lists that differ.
-- Roll call: V|who|version|r asks everyone online to reply with their check-in.
local lastRollCall=0
local function rollCall(force)
  if not force and now()-lastRollCall<30 then return end
  lastRollCall=now()
  addonSend('V|'..key()..'|'..VERSION..'|r')
  sendSummary()
end
-- Once a second: while the game blocks our messages (instances, combat), drop what's queued (it would never
-- arrive). Returns true when the block lifts, so the caller can check in with the guild and catch up.
GF.sinceBlockCheck=1
function GF.watchBlocked(elapsed)
  GF.sinceBlockCheck=GF.sinceBlockCheck+elapsed
  if GF.sinceBlockCheck<1 then return end
  GF.sinceBlockCheck=0
  local blocked=GF.messagingBlocked()
  if blocked then
    GF.held=true
    GF.heldDropped=(GF.heldDropped or 0)+GF.queuedCount()
    wipe(GF.profQueue); wipe(recipeQueue); wipe(GF.legacyQueue)
  elseif GF.held then
    GF.held=false
    return true
  end
end
local function doSync()
  save()
  if checkCooldowns() then queueCooldowns() end
  rollCall(true); requestUpdate()
  log(T('Guild sync request sent.'))
end
function GF.doPush()
  save(); fullQueuedAt={}; catalogQueuedAt={}; GF.shareAllRecipes(true); checkCooldowns(); queueCooldowns()
  for prof in pairs(craftable) do GF.queueCatalog(prof) end
  log(T('Sharing all of your recipes with the guild ({1} messages queued).',GF.queuedCount()),true)
end
function GF.doRefresh()
  save(); announce(true); scanRecipes(); checkCooldowns(); requestUpdate()
  log(T('Local professions refreshed and shared.'))
end
-- The window's Sync button: rescan and share your own professions, then ask the guild what changed.
function GF.syncNow()
  save(); scanRecipes(); if checkCooldowns() then queueCooldowns() end
  rollCall(true); requestUpdate()
  log(T('Your professions shared; guild sync request sent.'))
end

-- Guild roster: who is online, when offline members were last seen, and who runs GuildForge.
function GF.refreshRoster()
  wipe(guildOnline); wipe(guildLastSeen); wipe(guildMembers); rosterHasOffline=false
  if not (IsInGuild and IsInGuild() and GetNumGuildMembers and GetGuildRosterInfo) then return end
  for i=1,GetNumGuildMembers() do
    local name,_,_,_,_,_,_,_,online=GetGuildRosterInfo(i)
    local id=nameId(name)
    if id then
      guildMembers[id]=true
      if online then
        guildOnline[id]=true; guildLastSeen[id]=0
      else
        rosterHasOffline=true
      end
      if not online and GetGuildRosterLastOnline then
        local years,months,days,hours=GetGuildRosterLastOnline(i)
        if tonumber(years) then
          guildLastSeen[id]=((((years*365)+(months or 0)*30+(days or 0))*24)+(hours or 0))*3600
        end
      end
    end
  end
end
function GF.guildBucketKey()
  if not (IsInGuild and IsInGuild()) then return GF.forever and 'No guild' or 'No guild - '..realm() end
  local name=GetGuildInfo and GetGuildInfo('player')
  if not name or isSecret(name) then return nil end
  if GF.forever then return name end
  return name..' - '..realm()
end
-- Points db at the current guild's members; returns true when the guild changed.
local function selectGuild()
  if not GuildForgeDB or not playerName() then return false end
  local bucket=GF.guildBucketKey()
  if not bucket or bucket==currentGuild then return false end
  GuildForgeDB.guilds[bucket]=GuildForgeDB.guilds[bucket] or {members={}}
  local members=GuildForgeDB.guilds[bucket].members
  for k,v in pairs(tempMembers) do if not members[k] then members[k]=v end end
  wipe(tempMembers)
  -- Bring your own recipes along from a guild this character left.
  local me=key()
  if not members[me] then
    for _,guild in pairs(GuildForgeDB.guilds) do
      local mine=guild.members and guild.members[me]
      if mine then
        members[me]={professions=mine.professions or {},updated=mine.updated,localPlayer=true,recipes=mine.recipes or {},cooldowns=mine.cooldowns or {},cdStamp=mine.cdStamp}
        break
      end
    end
  end
  currentGuild=bucket; db=members
  wipe(activeSeen); wipe(selectedCrafter)
  return true
end
-- Saved data keeps people who have since left the guild; only show current roster members.
-- The roster is only trusted when it's known to include offline members ("Show Offline" on, or offline entries seen).
function GF.rosterComplete()
  return next(guildMembers)~=nil and (rosterHasOffline or (GetGuildRosterShowOffline and GetGuildRosterShowOffline()))
end
local function currentMembers()
  if not db or not GF.rosterComplete() then return db or {} end
  local me=key()
  local list={}
  for who,record in pairs(db) do
    if who==me or guildMembers[nameId(who)] then list[who]=record end
  end
  return list
end
-- Deletes saved records for people who have left the guild.
function GF.pruneFormerMembers()
  if not db or db==tempMembers or not GF.rosterComplete() then return end
  local me=key()
  for who in pairs(db) do
    if who~=me and not guildMembers[nameId(who)] then db[who]=nil end
  end
end
local function requestRoster()
  if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster()
  elseif GuildRoster then GuildRoster() end
end
-- /gf debug: how names are read from the game, the roster and saved data, and the last messages.
function GF.debugReport()
  local function say(s) log(s,true) end
  local first,second=UnitName('player')
  local iface=GetBuildInfo and select(4,GetBuildInfo())
  say(string.format('client: interface %s (%s); UnitName: %s / %s; realm: %s',GF.safeText(iface),GF.forever and 'Forever' or 'Classic',GF.safeText(first),GF.safeText(second),realm()))
  say('you: '..key()..'  id='..tostring(nameId(key())))
  local C=C_ChatInfo or {}
  local function flag(fn) if not fn then return 'n/a' end return GF.safeText(fn()) end
  say(string.format('sending held: %s (WoW says restricted=%s, lockdown=%s, in instance=%s; restricted is true on Forever even when sending works); messages not sent while held: %d',
    tostring(GF.messagingBlocked()),flag(C.AreOutgoingAddonChatMessagesRestricted),flag(C.InChatMessagingLockdown),GF.safeText(IsInInstance and IsInInstance()),GF.heldDropped or 0))
  local count=0; for _ in pairs(guildMembers) do count=count+1 end
  say(string.format('roster: %d members read; complete=%s; you found in roster=%s',count,tostring(GF.rosterComplete() and true or false),tostring(guildMembers[nameId(key())]==true)))
  if GetNumGuildMembers and GetGuildRosterInfo then
    for i=1,math.min(4,GetNumGuildMembers()) do
      local name=GetGuildRosterInfo(i)
      say('   roster #'..i..': "'..GF.safeText(name)..'"  id='..tostring(nameId(name)))
    end
  end
  for who,record in pairs(db or {}) do
    local id=nameId(who)
    local profs,lists={},{}
    for _,p in ipairs(record.professions or {}) do profs[#profs+1]=p.name end
    for prof,list in pairs(record.recipes or {}) do lists[#lists+1]=prof..' '..#list end
    say('   saved: "'..who..'"  professions: '..(#profs>0 and table.concat(profs,', ') or 'none')..'; recipes: '..(#lists>0 and table.concat(lists,', ') or 'none')
      ..(guildMembers[id] and '' or '  |cffff5a5aNOT IN ROSTER (hidden, will be pruned)|r'))
  end
  say('your check-in: '..GF.safeText(GF.summaryPayload() or 'none yet')..'  (numbers in base 36; r<profession>:<count>:<hash> per recipe list, none until a profession window is scanned)')
  local registered=C_ChatInfo and C_ChatInfo.IsAddonMessagePrefixRegistered
  local function reg(p) return tostring(registered and registered(p)) end
  local results=GF.prefixResults or {}
  say(string.format('channels: registered=%s/%s/%s (results %s/%s/%s); addon messages heard: %d from any addon, %d GuildForge',
    reg(PREFIX),reg(RECIPE_PREFIX),reg(LEGACY_PREFIX),tostring(results[1]),tostring(results[2]),tostring(results[3]),GF.addonEvents or 0,GF.ourEvents or 0))
  say('last messages (all of them: /gf log):')
  for i=math.max(1,#GF.trace-11),#GF.trace do
    say('   '..GF.trace[i]:gsub('|','||'):gsub('REJECTED','|cffff5a5aREJECTED|r'))
  end
end
function GF.versionLabel(id)
  local version=addonVersions[id]
  if version==nil then return T('version unknown') end
  if version=='' then return T('older version') end
  return 'v'..version
end
-- Names of guildmates online with GuildForge (you first); withVersions appends each one's version.
local function activeUsers(withVersions)
  local me=nameId(key())
  local list={}
  local rosterKnown=next(guildOnline)~=nil
  for id,name in pairs(activeSeen) do
    if id~=me and (not rosterKnown or guildOnline[id]) then
      list[#list+1]=withVersions and (name..'  |cff909090'..GF.versionLabel(id)..'|r') or name
    end
  end
  table.sort(list)
  table.insert(list,1,(playerName() or T('You'))..(withVersions and ('  |cff909090v'..VERSION..'|r') or ''))
  return list
end
function GF.markSeen(who)
  local id=nameId(who)
  if id and not activeSeen[id] then activeSeen[id]=displayName(who); if refreshMinimap then refreshMinimap() end end
end

-- Guild news: skill milestones, newly learned recipes and finished requests, found by comparing what
-- arrives with what was saved. Kept per guild, newest last, for the Home tab and the Discord bot. Recipes are
-- saved by ID (r) and named when shown.
GF.NEWS_MAX=150
function GF.guildStore()
  if not currentGuild or db==tempMembers or not GuildForgeDB then return nil end
  return GuildForgeDB.guilds[currentGuild]
end
function GF.newsList()
  local store=GF.guildStore()
  if not store then return {} end
  store.news=store.news or {}
  return store.news
end
function GF.addNews(entry)
  local store=GF.guildStore()
  if not store then return end
  store.news=store.news or {}
  local list=store.news
  entry.t=entry.t or now()
  for i=#list,math.max(1,#list-40),-1 do
    local e=list[i]
    if e.who==entry.who and e.kind==entry.kind and e.prof==entry.prof then
      -- A skill milestone within 6 hours of the last one replaces it, so a leveling spree is one line.
      if entry.kind=='skill' then
        if entry.t-(e.t or 0)<21600 then table.remove(list,i) end
        break
      end
      if entry.r and e.r==entry.r then return end
    end
  end
  list[#list+1]=entry
  while #list>GF.NEWS_MAX do table.remove(list,1) end
  requestUpdate()
end
-- Every 25 skill points is a milestone; a profession that wasn't there before was taken up.
-- No news the first time we hear about someone: that's catching up, not something new.
function GF.skillNews(who,old,new)
  if type(old)~='table' or #old==0 or type(new)~='table' then return end
  local before={}
  for _,p in ipairs(old) do before[p.name]=tonumber(p.rank) or 0 end
  for _,p in ipairs(new) do
    local was,rank=before[p.name],tonumber(p.rank) or 0
    if not was then GF.addNews({who=who,kind='took',prof=p.name,value=rank})
    elseif rank>=25 and math.floor(rank/25)>math.floor(was/25) then
      GF.addNews({who=who,kind='skill',prof=p.name,value=math.floor(rank/25)*25})
    end
  end
end
function GF.othersKnow(who,prof,tok)
  for other,record in pairs(db or {}) do
    local list=other~=who and record.recipes and record.recipes[prof]
    if type(list)=='table' then for _,t in ipairs(list) do if t==tok then return true end end end
  end
  return false
end
-- New recipes in a list: each one, or a count when there are many (plus any nobody else knows).
function GF.recipeNews(who,prof,old,new)
  if type(old)~='table' or #old==0 or type(new)~='table' then return end
  local had={}
  for _,t in ipairs(old) do had[t]=true end
  local fresh={}
  for _,t in ipairs(new) do if not had[t] then fresh[#fresh+1]=t end end
  if #fresh==0 then return end
  if #fresh>3 then GF.addNews({who=who,kind='learnedMany',prof=prof,value=#fresh}) end
  local firsts=0
  for _,t in ipairs(fresh) do
    local first=not GF.othersKnow(who,prof,t)
    if #fresh<=3 or (first and firsts<3) then
      if first then firsts=firsts+1 end
      GF.addNews({who=who,kind='learned',prof=prof,r=t,first=first or nil})
    end
  end
end
function GF.whoText(who)
  if who==key() then return '|cff40ff40'..T('You')..'|r' end
  return '|cffffffff'..displayName(who)..'|r'
end
function GF.newsText(e)
  local who=GF.whoText(e.who)
  local prof=GF.professionLabel(e.prof)
  if e.kind=='skill' then return T('{1} reached {2} {3}',who,'|cffffd100'..e.value..'|r',prof) end
  if e.kind=='took' then return T('{1} took up {2}',who,prof) end
  if e.kind=='learned' then
    local info=e.r and recipeInfo and recipeInfo[e.prof] and recipeInfo[e.prof][e.r]
    return T('{1} learned {2}',who,GF.recipeLabel(GF.recipeName(e.prof,e.r),info))..(e.first and ('  |cffff9933'..T('first in the guild')..'|r') or '')
  end
  if e.kind=='learnedMany' then return T('{1} learned {2} {3} recipes',who,e.value,prof) end
  if e.kind=='filled' then
    return T('{1} made {2} for {3}',who,((e.value or 1)>1 and (e.value..'× ') or '')..'|cffffd100'..GF.recipeName(e.prof,e.r)..'|r',GF.whoText(e.other))
  end
  return who
end
-- Request board: guildmates post what they need crafted, a crafter takes it, and the poster marks it done.
-- The poster's copy is the real one. Q|who|id~prof~recipe~qty~age~takenBy~note posts or updates a request;
-- Z|who|ids lists the poster's open ones (others are dropped); Y|crafter|poster~id takes one (~0 gives it
-- back); X|who|id~d or ~c closes one as done or cancelled. Check-ins carry q<hash> so late logins catch up.
-- Numbers and the recipe ID are base 36 (see GF.enc), so guildmates in any language know which recipe it is.
GF.REQUEST_DAYS=3
GF.REQUEST_MAX=5
function GF.requestBoard()
  local store=GF.guildStore()
  if not store then return nil end
  store.requests=store.requests or {}
  return store.requests
end
-- One poster's open requests by id, dropping expired ones.
function GF.requestsOf(who)
  local board=GF.requestBoard()
  local posted=board and board[who]
  local list={}
  for id,r in pairs(posted or {}) do
    if now()-(r.t or 0)>GF.REQUEST_DAYS*86400 then posted[id]=nil else r.who=who; list[#list+1]=r end
  end
  table.sort(list,function(a,b) return a.id<b.id end)
  return list
end
function GF.requestHash(who)
  local parts={}
  for _,r in ipairs(GF.requestsOf(who)) do parts[#parts+1]=r.id..':'..(r.takenBy or '') end
  return #parts>0 and listHash(parts) or 0
end
function GF.requestPayload(r)
  -- The note goes last, so a long name only shortens the note.
  return ('Q|'..key()..'|'..GF.enc(r.id)..'~'..GF.encProf(r.prof)..'~'..GF.encTok(r.tok)..'~'..GF.enc(r.qty)..'~'
    ..GF.enc(math.max(0,now()-r.t))..'~'..(r.takenBy or '')..'~'..(r.note or '')):sub(1,250)
end
function GF.sendRequest(r) addonSend(GF.requestPayload(r)) end
-- A request's recipe as it's named here.
function GF.requestName(r) return GF.recipeName(r.prof,r.tok) end
function GF.canMakeRequest(r) return GF.knowsRecipe(r.prof,r.tok) and not GF.requestIsBoP(r) end
function GF.requestIsBoP(r) return GF.isBindOnPickup(recipeInfo and recipeInfo[r.prof] and recipeInfo[r.prof][r.tok]) end
function GF.queueMyRequests()
  local list=GF.requestsOf(key())
  local ids={}
  for _,r in ipairs(list) do ids[#ids+1]=GF.enc(r.id) end
  addonSend('Z|'..key()..'|'..table.concat(ids,','))
  for _,r in ipairs(list) do GF.sendRequest(r) end
end
function GF.knowsRecipe(prof,tok)
  local list=db and db[key()] and db[key()].recipes and db[key()].recipes[prof]
  for _,t in ipairs(type(list)=='table' and list or {}) do if t==tok then return true end end
  return false
end
function GF.isOnline(who) return who==key() or guildOnline[nameId(who)]==true end
function GF.postRequest(prof,tok,qty,note)
  local board=GF.requestBoard()
  if not board or not craftable[prof] or type(tok)~='string' then log(T('Requests need a guild.'),true); return nil end
  if #GF.requestsOf(key())>=GF.REQUEST_MAX then
    log(T('You can have {1} open requests. Mark one done or cancel it first.',GF.REQUEST_MAX),true)
    return nil
  end
  if GF.requestIsBoP({prof=prof,tok=tok}) then
    log(T("{1} binds when it's made, so a guildmate can't craft it for you.",GF.recipeName(prof,tok)),true)
    return nil
  end
  GuildForgeDB.requestSeq=(GuildForgeDB.requestSeq or 0)+1
  local r={id=GuildForgeDB.requestSeq,prof=prof,tok=tok,qty=math.max(1,math.min(99,math.floor(tonumber(qty) or 1))),
    note=clean(note or ''):sub(1,60),t=now()}
  if r.note=='' then r.note=nil end
  board[key()]=board[key()] or {}
  board[key()][r.id]=r
  GF.sendRequest(r)
  log(T('Posted {1}× {2} on the request board.',r.qty,GF.requestName(r)),true)
  requestUpdate()
  return r
end
function GF.closeRequest(id,done)
  local board=GF.requestBoard()
  local r=board and board[key()] and board[key()][id]
  if not r then return end
  board[key()][id]=nil
  addonSend('X|'..key()..'|'..GF.enc(id)..'~'..(done and 'd' or 'c'))
  if done and r.takenBy then GF.addNews({who=r.takenBy,kind='filled',prof=r.prof,r=r.tok,value=r.qty,other=key()}) end
  requestUpdate()
end
-- Take a request (or give it back). The crafter whispers the poster, who has to be online to take it.
function GF.takeRequest(r,giveBack)
  if giveBack then
    if r.takenBy==key() then r.takenBy=nil end
  else
    if r.takenBy or not GF.isOnline(r.who) then return end
    r.takenBy=key()
    if SendChat then
      SendChat('[GuildForge] '..T('I can make {1}× {2} for you (from the request board).',r.qty,GF.requestName(r)),'WHISPER',nil,displayName(r.who))
    end
  end
  addonSend('Y|'..key()..'|'..r.who..'~'..GF.enc(r.id)..(giveBack and '~0' or ''))
  requestUpdate()
end
function GF.receiveRequest(action,who,extra)
  local board=GF.requestBoard()
  if not board then return end
  extra=extra or ''
  if action=='Q' then
    local id,p,w,qty,age,taken,note=extra:match('^(%w+)~(%w+)~([^~]+)~(%w+)~(%w+)~([^~]*)~?(.*)$')
    id,qty,age=GF.dec(id),GF.dec(qty),GF.dec(age)
    local prof,tok=p and GF.decProf(p),w and GF.decTok(w)
    if not (id and qty and age and tok and craftable[prof]) or age>GF.REQUEST_DAYS*86400 then return end
    board[who]=board[who] or {}
    local old=board[who][id]
    local r={id=id,prof=prof,tok=tok,qty=math.max(1,math.min(99,qty)),t=now()-age,
      takenBy=taken~='' and taken or nil,note=note~='' and clean(note):sub(1,60) or nil}
    board[who][id]=r
    -- Only fresh posts are announced, not the ones caught up on at login.
    r.fresh=not old and age<600 and not r.takenBy or nil
    GF.announceRequest(who,r)
  elseif action=='Z' then
    local keep={}
    for w in extra:gmatch('[^,]+') do local id=GF.dec(w); if id then keep[id]=true end end
    for id in pairs(board[who] or {}) do if not keep[id] then board[who][id]=nil end end
  elseif action=='X' then
    local w,how=extra:match('^(%w+)~?(%a?)$')
    local id=GF.dec(w)
    local list=board[who]
    local r=list and id and list[id]
    if not r then return end
    list[r.id]=nil
    if how=='d' and r.takenBy then GF.addNews({who=r.takenBy,kind='filled',prof=r.prof,r=r.tok,value=r.qty,other=who}) end
  elseif action=='Y' then
    local poster,w,back=extra:match('^(.-)~(%w+)~?(%d?)$')
    local id=GF.dec(w)
    local list=poster and board[poster]
    local r=list and id and list[id]
    if not r then return end
    if back=='0' then
      if r.takenBy==who then r.takenBy=nil end
    elseif not r.takenBy then
      r.takenBy=who
      if poster==key() then log(T('{1} will make your {2}.',displayName(who),GF.requestName(r)),true) end
    end
    -- The poster settles who has it when two crafters answer at once.
    if poster==key() then GF.sendRequest(r) end
  end
  requestUpdate()
end
function GF.announceRequest(who,r)
  if r.fresh and not r.takenBy and GF.canMakeRequest(r) then
    r.fresh=nil
    log(T('{1} needs {2}× {3}, which you can make. See Requests in GuildForge.',displayName(who),r.qty,GF.requestName(r)))
  end
end
-- Everyone's open requests (current guild members only), oldest first, filtered by a search term.
function GF.allRequests(term)
  local board=GF.requestBoard()
  local members=currentMembers()
  local list={}
  for who in pairs(board or {}) do
    if who==key() or members[who] or not GF.rosterComplete() then
      for _,r in ipairs(GF.requestsOf(who)) do
        local text=(GF.requestName(r)..' '..r.prof..' '..GF.professionLabel(r.prof)..' '..displayName(who)..' '..(r.note or '')):lower()
        if not term or term=='' or text:find(term,1,true) then list[#list+1]=r end
      end
    end
  end
  table.sort(list,function(a,b) return a.t<b.t end)
  return list
end
function GF.requestsYouCanMake()
  local n=0
  for _,r in ipairs(GF.allRequests()) do
    if r.who~=key() and not r.takenBy and GF.canMakeRequest(r) then n=n+1 end
  end
  return n
end

-- Display helpers
function GF.agoText(age)
  if age<60 then return T('just now') end
  if age<3600 then return T('{1}m ago',math.floor(age/60)) end
  if age<86400 then return T('{1}h ago',math.floor(age/3600)) end
  return T('{1}d ago',math.floor(age/86400))
end
function GF.updatedLabel(timestamp)
  if not timestamp or timestamp<=0 then return T('unknown') end
  return GF.agoText(math.max(0,now()-timestamp))
end
function GF.durationText(seconds)
  seconds=math.max(0,math.floor(seconds))
  if seconds>=86400 then return T('{1}d {2}h',math.floor(seconds/86400),math.floor((seconds%86400)/3600)) end
  if seconds>=3600 then return T('{1}h {2}m',math.floor(seconds/3600),math.floor((seconds%3600)/60)) end
  return T('{1}m',math.max(1,math.floor(seconds/60)))
end
function GF.availabilityText(c)
  if c.online then return '|cff40ff40'..T('Online')..'|r' end
  local ago=guildLastSeen[c.id]
  if ago then return '|cffa0a0a0'..T('Seen {1}',ago<3600 and T('within 1h') or GF.agoText(ago))..'|r' end
  return '|cff808080'..T('Offline')..'|r'
end
function GF.setDot(texture,online)
  if online then texture:SetVertexColor(.2,1,.2) else texture:SetVertexColor(.4,.4,.4) end
end
function GF.rankColor(rank)
  if rank>=300 then return 1,.5,0 end
  if rank>=225 then return .64,.21,.93 end
  if rank>=150 then return 0,.44,.87 end
  if rank>=75 then return .12,1,0 end
  return .62,.62,.62
end
function GF.rankTitle(max)
  return GF.localRankTitle(max>=300 and 4 or max>=225 and 3 or max>=150 and 2 or 1)
end
local function splitLink(link)
  if type(link)~='string' then return nil end
  local kind,id=link:match('^([ie])(%d+)$')
  return kind,tonumber(id)
end
-- Crafted items that bind when made can't be traded, so nobody else can make them for you. False until the
-- game has loaded the item; GET_ITEM_INFO_RECEIVED redraws once it has.
GF.bindCache={}
function GF.isBindOnPickup(info)
  local kind,id=splitLink(info and info.link)
  if kind~='i' or not GetItemInfo then return false end
  if GF.bindCache[id]~=nil then return GF.bindCache[id] end
  local name,_,_,_,_,_,_,_,_,_,_,_,_,bind=GetItemInfo(id)
  if not name then return false end
  GF.bindCache[id]=(bind==1)
  return GF.bindCache[id]
end
local function itemIcon(id)
  if not id then return nil end
  if GetItemIcon then return GetItemIcon(id) end
  if GetItemInfoInstant then return select(5,GetItemInfoInstant(id)) end
end
function GF.recipeIcon(prof,info)
  if info and info.icon then return info.icon end
  local kind,id=splitLink(info and info.link)
  if kind=='i' then return itemIcon(id) or QUESTION_ICON end
  if kind=='e' and GetSpellTexture then return GetSpellTexture(id) or professionIcons[prof] end
  return professionIcons[prof] or QUESTION_ICON
end
function GF.recipeLabel(name,info)
  local kind,id=splitLink(info and info.link)
  if kind=='i' then
    local _,_,quality=GetItemInfo(id)
    local color=quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    if color and color.hex then return color.hex..name..'|r' end
  end
  return '|cffffd100'..name..'|r'
end
local function reagentName(r)
  if r.id then
    local name=GetItemInfo(r.id)
    if name then return name end
  end
  return r.name or (r.id and T('Item #{1}',r.id)) or T('Unknown reagent')
end
local function bagCount(r)
  local lookup=r.id or r.name
  if not lookup or not GetItemCount then return 0,0 end
  local bags=GetItemCount(lookup) or 0
  local total=GetItemCount(lookup,true) or bags
  return bags,math.max(0,total-bags)
end
-- How many times the recipe can be made from your bags; nil when reagents are unknown.
local function craftableTimes(info)
  if not info or not info.reagents or #info.reagents==0 then return nil end
  local times,costs=math.huge,{}
  for _,r in ipairs(info.reagents) do
    local key=r.id or r.name
    if not key then return nil end
    costs[key]=(costs[key] or 0)+math.max(1,r.n or 1)
    times=math.min(times,math.floor(bagCount(r)/costs[key]))
  end
  return times
end
function GF.showLinkTooltip(owner,link)
  local kind,id=splitLink(link)
  if not kind then return false end
  GameTooltip:SetOwner(owner,'ANCHOR_RIGHT')
  GameTooltip:SetHyperlink((kind=='i' and 'item:' or 'enchant:')..id)
  return true
end
function GF.chatLinkFor(link)
  local kind,id=splitLink(link)
  if kind=='i' then return (select(2,GetItemInfo(id))) end
  if kind=='e' and GetSpellLink then return GetSpellLink(id) end
end
local function insertChatLink(link)
  local chatLink=GF.chatLinkFor(link)
  if chatLink and InsertChatLink then InsertChatLink(chatLink) end
end

-- Craft requests: whisper the best online crafter with the item link and the mats you already have.
function GF.craftTarget(r)
  for _,c in ipairs(r.crafters) do
    if not c.isMe and c.online then return c end
  end
end
-- fromBank: a guild bank craft order was just placed, so say the mats are on their way in the mail.
function GF.requestCraft(r,target,fromBank)
  if not (target and SendChat) then return end
  local message='[GuildForge] '..T('Hi {1}! Could you craft {2} for me?',target.character,GF.chatLinkFor(r.info and r.info.link) or r.name)
  local have={}
  for _,reagent in ipairs(r.info and r.info.reagents or {}) do
    local bags=bagCount(reagent)
    local need=reagent.n or 1
    if bags>0 then have[#have+1]=math.min(bags,need)..'/'..need..' '..reagentName(reagent) end
  end
  local tail=' '..(#have>0 and T('I have {1}.',table.concat(have,', ')) or T('Happy to bring mats or tip.'))
  if fromBank then tail=' '..T('The guild bank is mailing you the materials (GuildHold craft order).') end
  if #message+#tail>250 then tail=' '..(fromBank and T('The guild bank is mailing you the mats.') or T('I have some of the mats.')) end
  SendChat(message..tail,'WHISPER',nil,target.character)
  log(T('Whispered {1} about {2}.',target.character,r.name),true)
end

-- GuildHold (optional addon, folder GuildBankToons): shows guild bank stock and asks the bank for missing materials.
-- Looked up on every use rather than once at login: the bank addon can load late, and a guild gets its
-- first bank toon mid-session. Everything bank-related hides whenever this returns nil.
function GF.bankAPI()
  local api=GuildBankToonsAPI
  if type(api)~='table' or (tonumber(api.version) or 0)<1 then return nil end
  -- Hook once, even before HasBank is true, so the window redraws the moment a bank appears.
  if not GF.bankHooked and type(api.RegisterCallback)=='function' then
    GF.bankHooked=true
    pcall(api.RegisterCallback,requestRedraw)
  end
  local ok,has=pcall(api.HasBank)
  if ok and has==true then return api end
end
-- How many the guild bank has; nil when there's no bank to ask (or the reagent has no item id).
function GF.bankCount(reagent)
  local api=GF.bankAPI()
  if not (api and reagent and reagent.id) then return nil end
  local ok,n=pcall(api.Available,reagent.id)
  return ok and tonumber(n) or 0
end
-- What's still missing after your bags, from a list of {reagent=,need=}: {[itemID]=count} or nil.
-- The bank only deals in item ids, so reagents known by name alone are skipped.
function GF.bankMissing(list)
  local items,any={},false
  for _,n in ipairs(list) do
    local id=n.reagent.id
    if id then items[id]=(items[id] or 0)+n.need end
  end
  for id,need in pairs(items) do
    local short=need-bagCount({id=id})
    if short>0 then items[id]=short; any=true else items[id]=nil end
  end
  return any and items or nil
end
-- A recipe's reagents for qty crafts, in the shape shoppingNeeds and bankMissing use.
function GF.recipeNeeds(info,qty)
  local list={}
  for _,r in ipairs(info and info.reagents or {}) do list[#list+1]={reagent=r,need=(r.n or 1)*qty} end
  return list
end
-- True when the bank has at least one of the missing items; greys the button out otherwise.
function GF.bankHasAny(items)
  for id in pairs(items or {}) do
    if (GF.bankCount({id=id}) or 0)>0 then return true end
  end
  return false
end
function GF.itemCounts(items)
  local parts={}
  for id,count in pairs(items) do parts[#parts+1]=count..'× '..reagentName({id=id}) end
  table.sort(parts)
  return table.concat(parts,', ')
end
-- Places the request and reports it in chat. mailTo makes it a craft order mailed to that crafter.
-- Returns how many requests were made (0 when none).
function GF.bankRequest(items,note,mailTo)
  local api=GF.bankAPI()
  if not (api and items) then return 0 end
  local ok,ids,short,reason=pcall(api.Request,items,note,mailTo)
  if not ok then log(T('The guild bank request failed: {1}',tostring(ids)),true); return 0 end
  local made=type(ids)=='table' and #ids or 0
  short=type(short)=='table' and short or {}
  if made==0 then
    log(reason and T('No guild bank request made: {1}',tostring(reason)) or T('No guild bank request made.'),true)
    return 0
  end
  local got={}
  for id,count in pairs(items) do
    local left=count-(tonumber(short[id]) or 0)
    if left>0 then got[id]=left end
  end
  log((mailTo and T('Asked the guild bank for {1} ({2}), mailed to {3}.',GF.itemCounts(got),note,mailTo) or T('Asked the guild bank for {1} ({2}).',GF.itemCounts(got),note))
    ..' '..(made==1 and T('1 request waiting for approval.') or T('{1} requests waiting for approval.',made)),true)
  if next(short) then log(T("The guild bank couldn't cover: {1}.",GF.itemCounts(short)),true) end
  return made
end
-- Craft order: the bank mails the missing mats to the crafter, then the crafter gets the usual whisper.
function GF.craftOrder(r,target,qty)
  local items=GF.bankMissing(GF.recipeNeeds(r.info,qty))
  if not (target and items) then return 0 end
  local made=GF.bankRequest(items,'for '..qty..'× '..r.name,target.character)
  if made>0 then GF.requestCraft(r,target,true) end
  return made
end
-- Shopping list: recipes you plan to craft (by profession and recipe ID), combined into the mats you still need.
-- Keep the active list in the original field for existing installs and tooltips.
-- Only inactive lists live in otherLists, so saved data never relies on table aliases.
-- Each slot keeps a base batch. Scaling always starts from that snapshot, never from a
-- previous multiplier. A one-step undo protects both the list and its last saved kit.
function GF.kitAction(action)
  local d=GuildForgeDB
  local slot=d.shoppingSlot
  local kit=d.kits[slot]
  local function copy(items,multiple)
    local out={}
    for key,n in pairs(items) do out[key]=n*(multiple or 1) end
    return out
  end
  GF.kitUndo=GF.kitUndo or {}
  if action=='undo' then
    local last=GF.kitUndo[slot]
    if not last then return false end
    d.shopping,d.priorityRecipe[slot],d.kits[slot]=last.items,last.priority,last.kit
    GF.kitUndo[slot]=nil
  else
    if action=='save' then
      if not next(d.shopping) then return false end
    elseif not kit or (action~=1 and action~=2 and action~=5 and action~=10) then return false end
    GF.kitUndo[slot]={items=copy(d.shopping),priority=d.priorityRecipe[slot],kit=kit}
    if action=='save' then
      d.kits[slot]={items=copy(d.shopping),priority=d.priorityRecipe[slot]}
    else
      d.shopping=copy(kit.items,action)
      d.priorityRecipe[slot]=kit.priority
    end
  end
  requestUpdate()
  return true
end
function GF.switchList(slot)
  local d=GuildForgeDB
  if slot==d.shoppingSlot or (slot~=1 and slot~=2 and slot~=3) then return end
  d.otherLists[d.shoppingSlot]=d.shopping
  d.shopping=d.otherLists[slot] or {}
  d.otherLists[slot]=nil
  d.shoppingSlot=slot
  requestUpdate()
end
function GF.clearList()
  local d=GuildForgeDB
  if not next(d.shopping) then return end
  if GF.kitUndo then GF.kitUndo[d.shoppingSlot]=nil end
  d.clearedLists[d.shoppingSlot]=d.shopping
  d.shopping={}
  requestUpdate()
end
function GF.restoreList()
  local d=GuildForgeDB
  if next(d.shopping) or not d.clearedLists[d.shoppingSlot] then return end
  d.shopping=d.clearedLists[d.shoppingSlot]
  d.clearedLists[d.shoppingSlot]=nil
  requestUpdate()
end
function GF.shoppingKey(prof,tok) return prof..'|'..tok end
local function changeShopping(prof,tok,delta)
  local list=GuildForgeDB.shopping
  local k=GF.shoppingKey(prof,tok)
  if GF.kitUndo then GF.kitUndo[GuildForgeDB.shoppingSlot]=nil end
  local qty=(list[k] or 0)+delta
  list[k]=qty>0 and qty or nil
  local d=GuildForgeDB
  if qty<=0 and d.priorityRecipe[d.shoppingSlot]==k then d.priorityRecipe[d.shoppingSlot]=nil end
  requestUpdate()
end
local function shoppingEntries(slot)
  local entries={}
  local d=GuildForgeDB
  if not d then return entries end
  slot=slot or d.shoppingSlot
  local list=slot==d.shoppingSlot and d.shopping or d.otherLists[slot]
  for k,qty in pairs(list or {}) do
    local prof,tok=k:match('^([^|]+)|(.+)$')
    if prof then
      entries[#entries+1]={prof=prof,key=tok,name=GF.recipeName(prof,tok),qty=qty,info=recipeInfo and recipeInfo[prof] and recipeInfo[prof][tok]}
    end
  end
  local first=d.priorityRecipe and d.priorityRecipe[slot]
  for _,e in ipairs(entries) do e.first=GF.shoppingKey(e.prof,e.key)==first end
  table.sort(entries,function(a,b)
    if a.first~=b.first then return a.first end
    if a.name~=b.name then return a.name<b.name end
    if a.prof~=b.prof then return a.prof<b.prof end
    return a.key<b.key
  end)
  return entries
end
-- Combined reagent needs keyed by item id, plus a display order.
function GF.shoppingNeeds(entries)
  local needs,order={},{}
  for _,e in ipairs(entries or shoppingEntries()) do
    for _,r in ipairs(e.info and e.info.reagents or {}) do
      local k=r.id
      if k then
        local need=needs[k]
        if not need then need={reagent=r,need=0}; needs[k]=need; order[#order+1]=need end
        need.need=need.need+(r.n or 1)*e.qty
      end
    end
  end
  table.sort(order,function(a,b) return reagentName(a.reagent)<reagentName(b.reagent) end)
  return needs,order
end
function GF.listTitle(slot)
  return GuildForgeDB.listNames[slot] or T('List {1}',slot)
end
function GF.togglePriority(prof,tok)
  local d=GuildForgeDB
  local k=GF.shoppingKey(prof,tok)
  if not d.shopping[k] then return end
  if GF.kitUndo then GF.kitUndo[d.shoppingSlot]=nil end
  if d.priorityRecipe[d.shoppingSlot]==k then d.priorityRecipe[d.shoppingSlot]=nil
  else d.priorityRecipe[d.shoppingSlot]=k end
  requestUpdate()
end
-- Allocate complete crafts only. An incomplete recipe must not consume a shared stack.
function GF.allocateCrafts(entries,plan)
  local left={}
  for _,line in ipairs(plan.lines) do left[line.id]=line.packed end
  plan.crafts,plan.ready,plan.totalCrafts={},0,0
  for _,e in ipairs(entries) do
    local mats=e.info and e.info.reagents
    local costs,known={},mats and #mats>0
    for _,r in ipairs(mats or {}) do
      if not r.id or (r.n or 1)<=0 then known=false
      else costs[r.id]=(costs[r.id] or 0)+(r.n or 1) end
    end
    plan.totalCrafts=plan.totalCrafts+e.qty
    if known then
      local n=e.qty
      for id,cost in pairs(costs) do n=math.min(n,math.floor((left[id] or 0)/cost)) end
      for id,cost in pairs(costs) do left[id]=left[id]-n*cost end
      plan.crafts[GF.shoppingKey(e.prof,e.key)]=n
      plan.ready=plan.ready+n
    else plan.unknown=plan.unknown+1 end
  end
end
-- Keep stock in bags separate from expected deliveries. A pending request is not craftable.
function GF.supplyPlan(localOnly,slot)
  local entries=shoppingEntries(slot)
  local api
  if not localOnly and #entries>0 then api=GF.bankAPI() end
  local incoming={}
  if api and api.Incoming then
    local ok,counts=pcall(api.Incoming)
    if ok and type(counts)=='table' then incoming=counts end
  elseif api and api.Work then
    local ok,work=pcall(api.Work)
    if ok and work then incoming=work.incoming or {} end
  end
  local plan={slot=slot or GuildForgeDB.shoppingSlot,lines={},ask={},recipes=#entries,unknown=0,
    need=0,packed=0,bank=0,pending=0,short=0}
  local _,order=GF.shoppingNeeds(entries)
  for _,entry in ipairs(order) do
    local r,n=entry.reagent,entry.need
    local bags,personal=bagCount(r)
    local packed=math.min(n,bags)
    local bank=GuildForgeDB.usePersonalBank and math.min(personal,n-packed) or 0
    local pending=math.min(incoming[r.id] or 0,n-packed-bank)
    local short=n-packed-bank-pending
    if short>0 then plan.ask[r.id]=short end
    plan.need=plan.need+n
    plan.packed=plan.packed+packed
    plan.bank=plan.bank+bank
    plan.pending=plan.pending+pending
    plan.short=plan.short+short
    plan.lines[#plan.lines+1]={id=r.id,name=reagentName(r),need=n,packed=packed,bags=bags,
      bank=bank,pending=pending,short=short}
  end
  plan.title=GF.listTitle(plan.slot)
  GF.allocateCrafts(entries,plan)
  if api and api.Plan and next(plan.ask) then
    local ok,bundles,missing=pcall(api.Plan,plan.ask)
    if ok then plan.bundles,plan.missing=bundles,missing end
  end
  return plan
end

-- Compare IDs and quantities, not localized names or unspecified table order.
function GF.samePlan(a,b)
  local function same(x,y)
    for id,n in pairs(x) do if y[id]~=n then return false end end
    for id,n in pairs(y) do if x[id]~=n then return false end end
    return true
  end
  if a.slot~=b.slot or not same(a.ask,b.ask) or #(a.bundles or {})~=#(b.bundles or {}) then return false end
  for i,old in ipairs(a.bundles or {}) do
    local new=b.bundles[i]
    if old.bank~=new.bank or not same(old.items,new.items) then return false end
  end
  return true
end

-- Detached summaries for Village Command. No SavedVariables or request records are shared.
GuildForgeAPI={version=3,SupplyPlan=GF.supplyPlan}
function GuildForgeAPI.RegisterCallback(fn)
  if type(fn)=='function' then GF.listeners[fn]=true end
end
function GuildForgeAPI.PlanFor(slot)
  if slot==1 or slot==2 or slot==3 then return GF.supplyPlan(false,slot) end
end
function GuildForgeAPI.Lists()
  local d=GuildForgeDB
  local out={}
  for slot=1,3 do
    local active=slot==d.shoppingSlot
    local n=0
    for _ in pairs((active and d.shopping or d.otherLists[slot]) or {}) do n=n+1 end
    out[slot]={title=GF.listTitle(slot),active=active,recipes=n}
  end
  return out
end
function GuildForgeAPI.OpenList(slot)
  GF.switchList(slot)
  SlashCmdList.GUILDFORGE('shopping')
end
function GuildForgeAPI.Work()
  local list={}
  for _,r in ipairs(GF.allRequests()) do
    local taken=r.takenBy==key()
    if taken or (r.who~=key() and not r.takenBy and GF.canMakeRequest(r)) then
      list[#list+1]={taken=taken,name=GF.requestName(r),qty=r.qty,who=displayName(r.who),prof=GF.professionLabel(r.prof)}
    end
  end
  return list
end

-- Item tooltips: who in the guild crafts an item, which recipes use it, and shopping-list needs.
function GF.buildIndex()
  recipeIndex={craftedBy={},usedIn={}}
  local knownBy={}
  for who,record in pairs(currentMembers()) do
    if type(record)=='table' and type(record.recipes)=='table' then
      local character=displayName(who)
      for prof,list in pairs(record.recipes) do
        for _,tok in ipairs(type(list)=='table' and list or {}) do
          local k=prof..'|'..tok
          knownBy[k]=knownBy[k] or {}
          table.insert(knownBy[k],character)
        end
      end
    end
  end
  for prof,list in pairs(recipeInfo or {}) do
    for tok,info in pairs(list) do
      local item=type(info.link)=='string' and tonumber(info.link:match('^i(%d+)$'))
      local crafters=knownBy[prof..'|'..tok]
      if item and crafters then
        -- Two recipes can make the same item (Classic's transmutes to an essence): list each crafter once.
        local into=recipeIndex.craftedBy[item]
        if not into then into={}; recipeIndex.craftedBy[item]=into end
        for _,c in ipairs(crafters) do
          local dup=false
          for _,x in ipairs(into) do if x==c then dup=true; break end end
          if not dup then into[#into+1]=c end
        end
      end
      for _,r in ipairs(info.reagents or {}) do
        if r.id then
          recipeIndex.usedIn[r.id]=recipeIndex.usedIn[r.id] or {}
          table.insert(recipeIndex.usedIn[r.id],{prof,tok})
        end
      end
    end
  end
  indexDirty=false
end
function GF.shortList(list,limit)
  local out={}
  for i=1,math.min(limit,#list) do out[i]=list[i] end
  return table.concat(out,', ')..(#list>limit and (' +'..(#list-limit)) or '')
end
function GF.addTooltipLines(tooltip,id)
  if not settings().tooltips or not db or type(id)~='number' or isSecret(id) then return end
  if indexDirty or not recipeIndex then GF.buildIndex() end
  local crafters=recipeIndex.craftedBy[id]
  local usedIn=recipeIndex.usedIn[id]
  local need=(GF.shoppingNeeds())[id]
  if not (crafters or usedIn or need) then return end
  tooltip:AddLine(' ')
  if crafters then tooltip:AddLine('|cffe7c483GuildForge:|r '..T('crafted by {1}',GF.shortList(crafters,4)),.85,.85,.85,true) end
  if usedIn then
    local names,seen={},{}
    for _,u in ipairs(usedIn) do
      local n=GF.recipeName(u[1],u[2])
      if not seen[n] then seen[n]=true; names[#names+1]=n end
    end
    table.sort(names)
    tooltip:AddLine('|cffe7c483GuildForge:|r '..T('used in {1}',GF.shortList(names,3)),.85,.85,.85,true)
  end
  if need then
    local bags=GetItemCount and GetItemCount(id) or 0
    if bags<need.need then
      tooltip:AddLine('|cffe7c483GuildForge:|r '..T('need {1} more for your shopping list ({2}/{3})',need.need-bags,bags,need.need),1,.4,.4)
    else
      tooltip:AddLine('|cffe7c483GuildForge:|r '..T('enough for your shopping list ({1}/{2})',bags,need.need),.4,1,.4)
    end
  end
end
function GF.hookTooltips()
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item,function(tooltip,data)
      if tooltip==GameTooltip or tooltip==ItemRefTooltip then GF.addTooltipLines(tooltip,data and data.id) end
    end)
    return
  end
  for _,tooltip in ipairs({GameTooltip,ItemRefTooltip}) do
    if tooltip and tooltip.HookScript then
      tooltip:HookScript('OnTooltipSetItem',function(self)
        local _,link=self:GetItem()
        GF.addTooltipLines(self,itemId(link))
      end)
    end
  end
end

-- Guild data per profession. Kept until guild data changes (GF.dataVersion, bumped by requestUpdate), so bag
-- updates and timers only redraw instead of rebuilding it.
GF.gatherCache={}
function GF.gather(prof)
  local cached=GF.gatherCache[prof]
  if cached and cached.version==GF.dataVersion then return cached.crafters,cached.recipes,cached.byKey end
  local crafters,recipes,byKey={},{},{}
  local me=key()
  for who,record in pairs(currentMembers()) do
    if type(record)=='table' then
      local skill
      for _,p in ipairs(record.professions or {}) do if p.name==prof then skill=p; break end end
      local known=record.recipes and record.recipes[prof]
      if type(known)~='table' then known=nil end
      if skill or (known and #known>0) then
        local character=displayName(who)
        local c={key=who,character=character,rank=skill and tonumber(skill.rank) or 0,max=skill and tonumber(skill.max) or 0,updated=record.updated,recipeCount=known and #known or 0,isMe=(who==me)}
        c.id=nameId(who)
        c.online=c.isMe or guildOnline[c.id]==true
        crafters[#crafters+1]=c
        for _,tok in ipairs(known or {}) do
          if type(tok)=='string' then
            local r=byKey[tok]
            if not r then r={key=tok,name=GF.recipeName(prof,tok),crafters={}}; byKey[tok]=r; recipes[#recipes+1]=r end
            r.crafters[#r.crafters+1]=c
            if c.isMe then r.mine=true end
          end
        end
      end
    end
  end
  -- Online crafters first, then highest skill.
  local byAvailability=function(a,b)
    if a.online~=b.online then return a.online end
    if a.rank~=b.rank then return a.rank>b.rank end
    return a.character:lower()<b.character:lower()
  end
  table.sort(crafters,byAvailability)
  for _,r in ipairs(recipes) do table.sort(r.crafters,byAvailability) end
  -- Lowest skill level first, like the Not known in guild list; recipes with no level known go last.
  local info=recipeInfo and recipeInfo[prof] or {}
  for _,r in ipairs(recipes) do r.level=GF.recipeLevel(info[r.key]) or 9999 end
  table.sort(recipes,function(a,b)
    if a.level~=b.level then return a.level<b.level end
    if a.name~=b.name then return a.name<b.name end
    return a.key<b.key
  end)
  GF.gatherCache[prof]={version=GF.dataVersion,crafters=crafters,recipes=recipes,byKey=byKey}
  return crafters,recipes,byKey
end
function GF.hasProfession(prof)
  local crafters=GF.gather(prof)
  return #crafters>0
end
local function found(text,term) return text and text:lower():find(term,1,true)~=nil end
function GF.recipeMatches(r,prof,term)
  if term=='' or found(prof,term) or found(GF.professionLabel(prof),term) or found(r.name,term) then return true end
  for _,c in ipairs(r.crafters) do if found(c.character,term) then return true end end
  for _,reagent in ipairs(r.info and r.info.reagents or {}) do
    if found(reagentName(reagent),term) then return true end
  end
  return false
end
-- By name, for the A-Z sort.
local function byName(a,b) if a.name~=b.name then return a.name<b.name end return a.key<b.key end
function GF.professionData(prof,term)
  local crafters,recipes,byKey=GF.gather(prof)
  local filter=selectedCrafter[prof]
  local ui=GuildForgeDB and GuildForgeDB.ui or {}
  local matsOnly,onlineOnly=ui.matsOnly,ui.onlineOnly
  local d={crafters=crafters,recipes=recipes,crafterCount=#crafters,recipeCount=#recipes,fc={},fr={},bop={},bopTotal=0,unknown={},unknownTotal=0,ready=0,filter=filter}
  for _,c in ipairs(crafters) do
    if (term=='' or found(prof,term) or found(GF.professionLabel(prof),term) or found(c.character,term)) and (c.online or not onlineOnly) then
      d.fc[#d.fc+1]=c
    end
    if c.key==filter then d.filterName=c.character end
    if not d.top or c.rank>d.top.rank then d.top=c end
  end
  for _,r in ipairs(recipes) do
    r.info=recipeInfo and recipeInfo[prof] and recipeInfo[prof][r.key]
    r.times=craftableTimes(r.info)
    if (r.times or 0)>0 then d.ready=d.ready+1 end
    local byFilter=not filter
    if filter then for _,c in ipairs(r.crafters) do if c.key==filter then byFilter=true; break end end end
    -- Online only: someone online (you included) can make it right now.
    local byOnline=not onlineOnly
    if onlineOnly then for _,c in ipairs(r.crafters) do if c.online then byOnline=true; break end end end
    -- Bind on pickup goes in its own list: only its crafters can use it, so Have mats and Online only
    -- (which are about getting it made) don't apply.
    r.bop=GF.isBindOnPickup(r.info)
    if r.bop then
      d.bopTotal=d.bopTotal+1
      if byFilter and GF.recipeMatches(r,prof,term) then d.bop[#d.bop+1]=r end
    elseif byFilter and byOnline and GF.recipeMatches(r,prof,term) and (not matsOnly or (r.times or 0)>0) then d.fr[#d.fr+1]=r end
  end
  -- Recipes seen at trainers (or unlearned on Forever) that nobody in the guild has shared. A spell names one
  -- recipe, so recipes saved by their spell stay apart even when they make the same item (Goblin Mortar and The
  -- Mortar: Reloaded). A recipe saved by its item (a trainer that gave no spell) is matched by what it makes: it
  -- counts as known when someone in the guild crafts that item, and shows once when it's also saved by spell.
  local knownLinks,candidates={},{}
  for _,r in ipairs(recipes) do
    local info=recipeInfo and recipeInfo[prof] and recipeInfo[prof][r.key]
    if info and info.link then knownLinks[info.link]=true end
  end
  local infos=recipeInfo and recipeInfo[prof] or {}
  for tok,info in pairs(infos) do
    if type(info)=='table' and info.link and tok:match('^%d+$') then knownLinks[info.link]=true end
  end
  for tok,info in pairs(infos) do
    if not byKey[tok] and type(info)=='table' and info.source
      and (tok:match('^%d+$') or not (info.link and knownLinks[info.link])) then
      candidates[tok]=tok
    end
  end
  for _,tok in pairs(candidates) do
    local info=recipeInfo[prof][tok]
    d.unknownTotal=d.unknownTotal+1
    -- Nobody can share reagents for these, so skip the mat counting and leave them out of the filters.
    local r={key=tok,name=GF.recipeName(prof,tok),crafters={},info=info}
    if not filter and not matsOnly and not onlineOnly and GF.recipeMatches(r,prof,term) then d.unknown[#d.unknown+1]=r end
  end
  if ui.sortAZ then
    table.sort(d.fr,byName)
    table.sort(d.bop,byName)
    table.sort(d.unknown,byName)
  else
    -- Lowest profession skill first: the skill a recipe needs (trainers), else where it turns gray (Forever's
    -- profession window); recipes with neither go last.
    table.sort(d.unknown,function(a,b)
      local ra,rb=a.info.req or a.info.gray or 9999,b.info.req or b.info.gray or 9999
      if ra~=rb then return ra<rb end
      return byName(a,b)
    end)
  end
  if filter and not d.filterName then selectedCrafter[prof]=nil; d.filter=nil end
  return d
end
-- Counts and top crafter for every profession in one pass, for the All tab when nothing is searched.
function GF.professionOverview()
  local cached=GF.overviewCache
  if cached and cached.version==GF.dataVersion then return cached.out end
  local out={}
  for _,prof in ipairs(professions) do out[prof]={crafterCount=0,recipeCount=0,seen={}} end
  for who,record in pairs(currentMembers()) do
    if type(record)=='table' then
      for _,p in ipairs(record.professions or {}) do
        local o=out[p.name]
        if o then
          o.crafterCount=o.crafterCount+1
          local rank=tonumber(p.rank) or 0
          if not o.top or rank>o.top.rank then o.top={character=displayName(who),rank=rank} end
        end
      end
      for prof,list in pairs(type(record.recipes)=='table' and record.recipes or {}) do
        local o=out[prof]
        if o and type(list)=='table' then
          for _,tok in ipairs(list) do
            if not o.seen[tok] then o.seen[tok]=true; o.recipeCount=o.recipeCount+1 end
          end
        end
      end
    end
  end
  GF.overviewCache={version=GF.dataVersion,out=out}
  return out
end
function GF.gatherCooldowns(prof,term)
  local list,ready={},0
  local me=key()
  for who,record in pairs(currentMembers()) do
    if type(record)=='table' and type(record.cooldowns)=='table' then
      local character=displayName(who)
      for k,cd in pairs(record.cooldowns) do
        if type(cd)=='table' and (not prof or cd.prof==prof)
          and (term=='' or found(character,term) or found(GF.cooldownLabel(k),term) or found(cd.prof,term) or found(GF.professionLabel(cd.prof),term)) then
          local entry={character=character,isMe=(who==me),name=k,prof=cd.prof,readyAt=cd.readyAt or 0,updated=cd.updated}
          entry.online=entry.isMe or guildOnline[nameId(who)]==true
          entry.ready=entry.readyAt<=now()
          if entry.ready then ready=ready+1 end
          list[#list+1]=entry
        end
      end
    end
  end
  table.sort(list,function(a,b)
    if a.ready~=b.ready then return a.ready end
    if a.readyAt~=b.readyAt then return a.readyAt<b.readyAt end
    if a.character~=b.character then return a.character<b.character end
    return a.name<b.name
  end)
  return list,ready
end

-- Widget skinning and pooled list rows
local function skin(f,alpha,r,g,b)
  if not f.SetBackdrop then return end
  f:SetBackdrop({bgFile='Interface\\Tooltips\\UI-Tooltip-Background',edgeFile='Interface\\Tooltips\\UI-Tooltip-Border',tile=true,tileSize=16,edgeSize=12,insets={left=3,right=3,top=3,bottom=3}})
  f:SetBackdropColor(.08,.06,.04,alpha or .9)
  f:SetBackdropBorderColor(r or .78,g or .62,b or .32,1)
end
local function addHighlight(b,alpha)
  local hl=b:CreateTexture(nil,'HIGHLIGHT')
  hl:SetTexture('Interface\\QuestFrame\\UI-QuestTitleHighlight')
  hl:SetBlendMode('ADD'); hl:SetAllPoints(); hl:SetAlpha(alpha or .45)
  return hl
end
local function fontString(parent,template,justify)
  local fs=parent:CreateFontString(nil,'OVERLAY',template)
  fs:SetJustifyH(justify or 'LEFT')
  if fs.SetWordWrap then fs:SetWordWrap(false) end
  return fs
end
local function smallButton(parent,label,width)
  local b=CreateFrame('Button',nil,parent,'UIPanelButtonTemplate')
  b:SetSize(width,20); b:SetText(label)
  return b
end
-- Widen a button whose label runs longer in this language than in English; never narrower than its usual width.
GF.buttonWidths={}
function GF.fitButton(b,width)
  local base=GF.buttonWidths[b] or width or b:GetWidth()
  GF.buttonWidths[b]=base
  local fs=b.GetFontString and b:GetFontString()
  local w=fs and fs.GetStringWidth and fs:GetStringWidth()
  if type(w)=='number' and type(base)=='number' then b:SetWidth(math.max(base,math.ceil(w)+24)) end
end
-- A hint beside a settings button wraps before the panel's edge instead of running off it.
function GF.hintBeside(hint,panel)
  hint:SetPoint('RIGHT',panel,'RIGHT',-18,0); hint:SetJustifyH('LEFT')
end
function GF.iconSlot(b,size)
  b.iconBorder=b:CreateTexture(nil,'BORDER'); b.iconBorder:SetSize(size+2,size+2); b.iconBorder:SetColorTexture(0,0,0,.8)
  b.icon=b:CreateTexture(nil,'ARTWORK'); b.icon:SetSize(size,size); b.icon:SetPoint('CENTER',b.iconBorder,'CENTER'); b.icon:SetTexCoord(.07,.93,.07,.93)
end
local factories={}
factories.profHeader=function()
  local b=CreateFrame('Button',nil,scrollContent)
  b:SetHeight(34)
  local bg=b:CreateTexture(nil,'BACKGROUND'); bg:SetAllPoints(); bg:SetColorTexture(1,1,1,.035)
  b.icon=b:CreateTexture(nil,'ARTWORK'); b.icon:SetSize(26,26); b.icon:SetPoint('LEFT',6,0); b.icon:SetTexCoord(.07,.93,.07,.93)
  b.name=fontString(b,'GameFontNormal'); b.name:SetPoint('LEFT',b.icon,'RIGHT',10,0)
  b.info=fontString(b,'GameFontHighlightSmall','RIGHT'); b.info:SetPoint('RIGHT',-12,0)
  addHighlight(b,.3)
  return b
end
factories.section=function()
  local b=CreateFrame('Button',nil,scrollContent)
  b:SetHeight(24)
  b.toggle=b:CreateTexture(nil,'ARTWORK'); b.toggle:SetSize(16,16); b.toggle:SetPoint('LEFT',2,0)
  b.label=fontString(b,'GameFontNormal'); b.label:SetPoint('LEFT',b.toggle,'RIGHT',6,0)
  b.extra=fontString(b,'GameFontDisableSmall','RIGHT'); b.extra:SetPoint('RIGHT',-6,0)
  local line=b:CreateTexture(nil,'ARTWORK'); line:SetHeight(1); line:SetColorTexture(.85,.68,.3,.55)
  line:SetPoint('BOTTOMLEFT',2,1); line:SetPoint('BOTTOMRIGHT',-2,1)
  addHighlight(b,.3)
  return b
end
factories.crafter=function()
  local b=CreateFrame('Button',nil,scrollContent)
  b:SetHeight(20)
  b.stripe=b:CreateTexture(nil,'BACKGROUND'); b.stripe:SetAllPoints()
  b.selected=b:CreateTexture(nil,'BORDER'); b.selected:SetAllPoints()
  b.selected:SetTexture('Interface\\QuestFrame\\UI-QuestTitleHighlight'); b.selected:SetBlendMode('ADD'); b.selected:SetVertexColor(1,.75,.2)
  b.dot=b:CreateTexture(nil,'ARTWORK'); b.dot:SetTexture(DOT_TEXTURE); b.dot:SetSize(9,9); b.dot:SetPoint('LEFT',6,0)
  b.name=fontString(b,'GameFontHighlight'); b.name:SetPoint('LEFT',22,0); b.name:SetWidth(190)
  b.bar=CreateFrame('StatusBar',nil,b); b.bar:SetSize(160,13); b.bar:SetPoint('LEFT',220,0)
  b.bar:SetStatusBarTexture('Interface\\TargetingFrame\\UI-StatusBar')
  local barBg=b.bar:CreateTexture(nil,'BACKGROUND'); barBg:SetAllPoints(); barBg:SetColorTexture(0,0,0,.55)
  b.bar.text=fontString(b.bar,'GameFontHighlightSmall','CENTER'); b.bar.text:SetPoint('CENTER',0,0)
  b.recipes=fontString(b,'GameFontHighlightSmall'); b.recipes:SetPoint('LEFT',392,0); b.recipes:SetWidth(100)
  b.seen=fontString(b,'GameFontHighlightSmall','RIGHT'); b.seen:SetPoint('RIGHT',-8,0); b.seen:SetWidth(130)
  addHighlight(b)
  return b
end
factories.recipe=function()
  local b=CreateFrame('Button',nil,scrollContent)
  b:SetHeight(26)
  b.stripe=b:CreateTexture(nil,'BACKGROUND'); b.stripe:SetAllPoints()
  b.selected=b:CreateTexture(nil,'BORDER'); b.selected:SetAllPoints()
  b.selected:SetTexture('Interface\\QuestFrame\\UI-QuestTitleHighlight'); b.selected:SetBlendMode('ADD'); b.selected:SetVertexColor(1,.75,.2); b.selected:SetAlpha(.5)
  GF.iconSlot(b,22); b.iconBorder:SetPoint('LEFT',6,0)
  b.name=fontString(b,'GameFontNormal'); b.name:SetPoint('LEFT',b.iconBorder,'RIGHT',8,0); b.name:SetWidth(284)
  b.crafters=fontString(b,'GameFontHighlightSmall'); b.crafters:SetPoint('LEFT',330,0); b.crafters:SetWidth(180)
  b.mats=fontString(b,'GameFontHighlightSmall','RIGHT'); b.mats:SetPoint('RIGHT',-8,0); b.mats:SetWidth(120)
  addHighlight(b)
  return b
end
factories.reagent=function()
  local b=CreateFrame('Button',nil,scrollContent)
  b:SetHeight(19)
  b.icon=b:CreateTexture(nil,'ARTWORK'); b.icon:SetSize(16,16); b.icon:SetPoint('LEFT',0,0); b.icon:SetTexCoord(.07,.93,.07,.93)
  b.name=fontString(b,'GameFontHighlightSmall'); b.name:SetPoint('LEFT',b.icon,'RIGHT',6,0); b.name:SetWidth(220)
  b.count=fontString(b,'GameFontHighlightSmall'); b.count:SetPoint('LEFT',250,0); b.count:SetWidth(320)
  addHighlight(b,.25)
  return b
end
factories.listTabs=function()
  local f=CreateFrame('Frame',nil,scrollContent)
  f:SetHeight(60); f.cards={}
  for i=1,3 do
    local b=CreateFrame('Button',nil,f)
    b:SetPoint('TOPLEFT',(i-1)*214,0); b:SetSize(208,58)
    b.bg=b:CreateTexture(nil,'BACKGROUND'); b.bg:SetAllPoints()
    b.title=fontString(b,'GameFontNormal'); b.title:SetPoint('TOPLEFT',9,-8); b.title:SetWidth(190)
    b.status=fontString(b,'GameFontHighlightSmall'); b.status:SetPoint('TOPLEFT',9,-27); b.status:SetWidth(190)
    b.progress=CreateFrame('StatusBar',nil,b); b.progress:SetSize(190,5); b.progress:SetPoint('BOTTOMLEFT',9,7)
    b.progress:SetStatusBarTexture('Interface\\TargetingFrame\\UI-StatusBar')
    local bg=b.progress:CreateTexture(nil,'BACKGROUND'); bg:SetAllPoints(); bg:SetColorTexture(0,0,0,.65)
    addHighlight(b)
    f.cards[i]=b
  end
  return f
end
factories.kit=function()
  local f=CreateFrame('Frame',nil,scrollContent)
  f:SetHeight(26)
  f.save=smallButton(f,'',138); f.save:SetPoint('LEFT',0,0)
  f.scale={}
  for i,n in ipairs({1,2,5,10}) do
    local b=smallButton(f,'×'..n,44); b:SetPoint('LEFT',142+(i-1)*48,0)
    b:SetScript('OnClick',function() GF.kitAction(n); update() end)
    f.scale[i]=b
  end
  f.undo=smallButton(f,'',98); f.undo:SetPoint('LEFT',336,0)
  f.review=smallButton(f,'',188); f.review:SetPoint('LEFT',438,0)
  f.save:SetScript('OnClick',function() GF.kitAction('save'); update() end)
  f.undo:SetScript('OnClick',function() GF.kitAction('undo'); update() end)
  f.review:SetScript('OnClick',function()
    local api=GuildBankToonsAPI
    if api and api.OpenSupplies then api.OpenSupplies('craft',GuildForgeDB.shoppingSlot) end
  end)
  return f
end
factories.matMeter=function()
  local f=CreateFrame('Frame',nil,scrollContent)
  f:SetHeight(37)
  f.title=fontString(f,'GameFontNormal'); f.title:SetPoint('TOPLEFT',2,-2); f.title:SetWidth(260)
  f.info=fontString(f,'GameFontHighlightSmall','RIGHT'); f.info:SetPoint('TOPRIGHT',-8,-2); f.info:SetWidth(358)
  f.segments={}
  local bg=f:CreateTexture(nil,'BACKGROUND'); bg:SetSize(622,9); bg:SetPoint('BOTTOMLEFT',2,5); bg:SetColorTexture(0,0,0,.55)
  for i,c in ipairs({{.28,.81,.47},{.36,.69,1},{.69,.53,.97},{1,.55,.21}}) do
    local strip=f:CreateTexture(nil,'ARTWORK'); strip:SetHeight(9)
    strip:SetColorTexture(c[1],c[2],c[3],1); f.segments[i]=strip
  end
  return f
end

factories.actions=function()
  local f=CreateFrame('Frame',nil,scrollContent)
  f:SetHeight(26)
  f.b1=smallButton(f,'',140); f.b1:SetPoint('LEFT',0,0)
  f.b2=smallButton(f,'',110); f.b2:SetPoint('LEFT',f.b1,'RIGHT',6,0)
  f.b3=smallButton(f,'',110); f.b3:SetPoint('LEFT',f.b2,'RIGHT',6,0)
  f.text=fontString(f,'GameFontDisableSmall'); f.text:SetPoint('LEFT',f.b3,'RIGHT',10,0)
  return f
end
-- Guild bank buttons, a row of their own so the existing actions keep their place when there's no bank.
factories.bankActions=function()
  local f=CreateFrame('Frame',nil,scrollContent)
  f:SetHeight(26)
  f.b1=smallButton(f,'',170); f.b1:SetPoint('LEFT',0,0)
  f.b2=smallButton(f,'',180); f.b2:SetPoint('LEFT',f.b1,'RIGHT',6,0)
  f.text=fontString(f,'GameFontDisableSmall'); f.text:SetPoint('LEFT',f.b2,'RIGHT',10,0)
  return f
end
-- A guild bank button: greyed out with the reason when there's nothing to ask for, the request in its
-- tooltip otherwise. Disabled buttons only show tooltips with motion scripts on.
function GF.setBankButton(b,label,items,why,onClick)
  b:SetText(label); b:Show(); GF.fitButton(b)
  if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
  if not why and not GF.bankHasAny(items) then why=T('The guild bank has none of these right now') end
  if why then b:Disable() else b:Enable() end
  b:SetScript('OnClick',function() releaseSearchFocus(); if not why then onClick() end end)
  b:SetScript('OnEnter',function(self)
    GameTooltip:SetOwner(self,'ANCHOR_RIGHT')
    GameTooltip:AddLine(label,1,.82,0)
    if why then GameTooltip:AddLine(why,1,.5,.3,true) else GameTooltip:AddLine(T('Asks for {1}',GF.itemCounts(items)),.8,.8,.8,true) end
    GameTooltip:Show()
  end)
  b:SetScript('OnLeave',GameTooltip_Hide)
end
-- Guild bank stock after the bag counts on a reagent line; empty when there's no bank.
function GF.bankText(reagent)
  local n=GF.bankCount(reagent)
  if not n then return '' end
  return '  '..(n>0 and '|cffe7c483' or '|cff808080')..T('Guild bank: {1}',n)..'|r'
end
factories.shopItem=function()
  local b=CreateFrame('Button',nil,scrollContent)
  b:SetHeight(26)
  b.stripe=b:CreateTexture(nil,'BACKGROUND'); b.stripe:SetAllPoints()
  GF.iconSlot(b,22); b.iconBorder:SetPoint('LEFT',6,0)
  b.name=fontString(b,'GameFontNormal'); b.name:SetPoint('LEFT',b.iconBorder,'RIGHT',8,0); b.name:SetWidth(250)
  b.prof=fontString(b,'GameFontDisableSmall'); b.prof:SetPoint('LEFT',300,0); b.prof:SetWidth(110)
  b.status=fontString(b,'GameFontHighlightSmall'); b.status:SetPoint('LEFT',410,0); b.status:SetWidth(90)
  b.remove=smallButton(b,'X',24); b.remove:SetPoint('RIGHT',-4,0)
  b.plus=smallButton(b,'+',24); b.plus:SetPoint('RIGHT',b.remove,'LEFT',-8,0)
  b.qty=fontString(b,'GameFontHighlight','CENTER'); b.qty:SetPoint('RIGHT',b.plus,'LEFT',-2,0); b.qty:SetWidth(28)
  b.minus=smallButton(b,'-',24); b.minus:SetPoint('RIGHT',b.qty,'LEFT',-2,0)
  addHighlight(b)
  return b
end
factories.cooldown=function()
  local b=CreateFrame('Button',nil,scrollContent)
  b:SetHeight(20)
  b.stripe=b:CreateTexture(nil,'BACKGROUND'); b.stripe:SetAllPoints()
  b.dot=b:CreateTexture(nil,'ARTWORK'); b.dot:SetTexture(DOT_TEXTURE); b.dot:SetSize(9,9); b.dot:SetPoint('LEFT',6,0)
  b.icon=b:CreateTexture(nil,'ARTWORK'); b.icon:SetSize(16,16); b.icon:SetPoint('LEFT',20,0); b.icon:SetTexCoord(.07,.93,.07,.93)
  b.text=fontString(b,'GameFontHighlight'); b.text:SetPoint('LEFT',b.icon,'RIGHT',6,0); b.text:SetWidth(400)
  b.status=fontString(b,'GameFontHighlightSmall','RIGHT'); b.status:SetPoint('RIGHT',-8,0); b.status:SetWidth(150)
  addHighlight(b)
  return b
end
factories.note=function()
  local f=CreateFrame('Frame',nil,scrollContent)
  f.text=f:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall')
  f.text:SetPoint('TOPLEFT',0,-2); f.text:SetJustifyH('LEFT'); f.text:SetJustifyV('TOP')
  return f
end
factories.news=function()
  local b=CreateFrame('Button',nil,scrollContent)
  b:SetHeight(20)
  b.stripe=b:CreateTexture(nil,'BACKGROUND'); b.stripe:SetAllPoints()
  b.icon=b:CreateTexture(nil,'ARTWORK'); b.icon:SetSize(16,16); b.icon:SetPoint('LEFT',6,0); b.icon:SetTexCoord(.07,.93,.07,.93)
  b.text=fontString(b,'GameFontHighlight'); b.text:SetPoint('LEFT',b.icon,'RIGHT',6,0); b.text:SetWidth(500)
  b.when=fontString(b,'GameFontDisableSmall','RIGHT'); b.when:SetPoint('RIGHT',-8,0); b.when:SetWidth(80)
  addHighlight(b,.25)
  return b
end
factories.request=function()
  local b=CreateFrame('Button',nil,scrollContent)
  b:SetHeight(26)
  b.stripe=b:CreateTexture(nil,'BACKGROUND'); b.stripe:SetAllPoints()
  b.dot=b:CreateTexture(nil,'ARTWORK'); b.dot:SetTexture(DOT_TEXTURE); b.dot:SetSize(9,9); b.dot:SetPoint('LEFT',6,0)
  GF.iconSlot(b,22); b.iconBorder:SetPoint('LEFT',20,0)
  b.name=fontString(b,'GameFontNormal'); b.name:SetPoint('LEFT',b.iconBorder,'RIGHT',8,0); b.name:SetWidth(210)
  b.info=fontString(b,'GameFontHighlightSmall'); b.info:SetPoint('LEFT',270,0); b.info:SetWidth(190)
  b.b1=smallButton(b,'',96); b.b1:SetPoint('RIGHT',-4,0)
  b.b2=smallButton(b,'',76); b.b2:SetPoint('RIGHT',b.b1,'LEFT',-4,0)
  addHighlight(b)
  return b
end
local pools={}
local function acquire(kind)
  local pool=pools[kind]
  if not pool then pool={used=0}; pools[kind]=pool end
  pool.used=pool.used+1
  local w=pool[pool.used]
  if not w then w=factories[kind](); pool[pool.used]=w end
  w:ClearAllPoints(); w:Show()
  return w
end
function GF.releaseAll()
  for _,pool in pairs(pools) do
    for i=1,#pool do pool[i]:Hide() end
    pool.used=0
  end
end
function GF.toggleTexture(open)
  return open and 'Interface\\Buttons\\UI-MinusButton-Up' or 'Interface\\Buttons\\UI-PlusButton-Up'
end
function GF.showCrafterTooltip(owner,prof,c)
  GameTooltip:SetOwner(owner,'ANCHOR_RIGHT')
  GameTooltip:AddLine(c.character..(c.isMe and (' ('..T('You')..')') or ''),1,.82,0)
  local label=GF.professionLabel(prof)
  GameTooltip:AddLine(c.max>0 and (label..'  '..c.rank..' / '..c.max..'  ('..GF.rankTitle(c.max)..')') or (label..'  '..T('skill not shared')),1,1,1)
  GameTooltip:AddLine(T('{1} recipes shared',c.recipeCount),.8,.8,.8)
  GameTooltip:AddLine(GF.availabilityText(c),1,1,1)
  local record=db and db[c.key]
  GameTooltip:AddLine(T('Data updated {1}',GF.updatedLabel(record and record.updated or c.updated)),.6,.6,.6)
  if c.isMe then GameTooltip:AddLine('GuildForge v'..VERSION,.6,.6,.6)
  elseif activeSeen[c.id] then GameTooltip:AddLine('GuildForge '..GF.versionLabel(c.id),.6,.6,.6) end
  GameTooltip:AddLine(' ')
  GameTooltip:AddLine(T('Click to show only their recipes'),.4,.8,1)
  GameTooltip:Show()
end

-- A request on the board, with the buttons that fit who's looking: the poster marks it done or cancels it,
-- a guildmate who knows the recipe takes it, and whoever took it can whisper or give it back.
function GF.setRowButton(b,label,enabled,tip,onClick)
  b:SetText(label); b:Show(); GF.fitButton(b)
  if enabled then b:Enable() else b:Disable() end
  if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
  b:SetScript('OnClick',function() releaseSearchFocus(); if enabled then onClick(); update() end end)
  b:SetScript('OnEnter',function(self)
    GameTooltip:SetOwner(self,'ANCHOR_RIGHT'); GameTooltip:AddLine(label,1,.82,0); GameTooltip:AddLine(tip,.85,.85,.85,true); GameTooltip:Show()
  end)
  b:SetScript('OnLeave',GameTooltip_Hide)
end
function GF.addRequestRow(ctx,r)
  local b=acquire('request')
  ctx.nextStripe(b.stripe,.045)
  local mine=r.who==key()
  local online=GF.isOnline(r.who)
  GF.setDot(b.dot,online)
  local shown=GF.requestName(r)
  local info=recipeInfo[r.prof] and recipeInfo[r.prof][r.tok]
  b.icon:SetTexture(GF.recipeIcon(r.prof,info))
  b.name:SetText((r.qty>1 and ('|cffffffff'..r.qty..'×|r ') or '')..GF.recipeLabel(shown,info))
  local state=''
  if r.takenBy then state='  ·  |cff8fb8ff'..(r.takenBy==key() and T('you are making it') or T('{1} is on it',displayName(r.takenBy)))..'|r' end
  b.info:SetText('|cffa0a0a0'..(mine and T('You') or displayName(r.who))..'  ·  '..GF.agoText(now()-r.t)..'|r'..state)
  b.b2:Hide()
  if mine then
    GF.setRowButton(b.b1,T('Done'),true,r.takenBy and T('You got it: take it off the board and credit {1} in guild news.',displayName(r.takenBy)) or T('You got it: take it off the board.'),
      function() GF.closeRequest(r.id,true) end)
    GF.setRowButton(b.b2,T('Cancel'),true,T('Take it off the board without it being made.'),function() GF.closeRequest(r.id,false) end)
  elseif r.takenBy==key() then
    GF.setRowButton(b.b1,T('Whisper'),online and ChatFrame_SendTell~=nil,online and T('Start a whisper to {1}.',displayName(r.who)) or T('{1} is offline.',displayName(r.who)),
      function() ChatFrame_SendTell(displayName(r.who)) end)
    GF.setRowButton(b.b2,T('Give back'),true,T('Let someone else take it.'),function() GF.takeRequest(r,true) end)
  elseif r.takenBy then
    GF.setRowButton(b.b1,T('Taken'),false,T('{1} is making this.',displayName(r.takenBy)),nil)
  elseif GF.requestIsBoP(r) then
    GF.setRowButton(b.b1,T('Bind on pickup'),false,T("It binds when it's made, so it can't be traded. {1} can cancel it.",displayName(r.who)),nil)
  else
    local knows=GF.canMakeRequest(r)
    local why=not knows and T("You don't know this recipe.") or (not online and T('{1} is offline; take it when they are on.',displayName(r.who)))
    GF.setRowButton(b.b1,T("I'll make it"),not why,why or T("Tell {1} you'll make it (whispers them) and mark it taken for the guild.",displayName(r.who)),
      function() GF.takeRequest(r) end)
  end
  b:SetScript('OnEnter',function(self)
    if not GF.showLinkTooltip(self,info and info.link) then GameTooltip:SetOwner(self,'ANCHOR_RIGHT'); GameTooltip:AddLine(shown,1,.82,0) end
    GameTooltip:AddLine(' ')
    GameTooltip:AddLine(T('{1} asked for {2} ({3}), {4}',mine and T('You') or displayName(r.who),r.qty,GF.professionLabel(r.prof),GF.agoText(now()-r.t)),1,1,1)
    if r.note then GameTooltip:AddLine('"'..r.note..'"',.9,.85,.6,true) end
    GameTooltip:AddLine(T('Requests close after {1} days.',GF.REQUEST_DAYS),.6,.6,.6)
    GameTooltip:Show()
  end)
  b:SetScript('OnLeave',GameTooltip_Hide)
  b:SetScript('OnClick',function()
    releaseSearchFocus()
    if IsModifiedClick and IsModifiedClick('CHATLINK') then insertChatLink(info and info.link) end
  end)
  ctx.place(b,26,8)
end
function GF.drawRequests(ctx)
  local canMake,making,mine,rest={},{},{},{}
  for _,r in ipairs(GF.allRequests(ctx.term)) do
    if r.who==key() then mine[#mine+1]=r
    elseif r.takenBy==key() then making[#making+1]=r
    elseif not r.takenBy and GF.canMakeRequest(r) then canMake[#canMake+1]=r
    else rest[#rest+1]=r end
  end
  local function group(id,label,list,empty)
    if #list==0 and not empty then return end
    if ctx.addSection(id,label,#list>0 and tostring(#list) or '') then
      if #list==0 then ctx.addNote(empty,16) end
      for _,r in ipairs(list) do GF.addRequestRow(ctx,r) end
    end
  end
  group('req|can',T('You can make'),canMake)
  group('req|making',T("You're making"),making)
  group('req|mine',T('Your requests'),mine,T('Expand any recipe and click {1} to ask the guild for it. Guildmates who can make it see it here and in chat.','|cffffd100'..T('Request')..'|r'))
  group('req|rest',T('Other requests'),rest)
  headerIcon:SetTexture(professionIcons.Requests)
  headerTitle:SetText(T('Request Board'))
  headerSub:SetText(T('{1} open',#canMake+#making+#mine+#rest)..'  ·  |cff40ff40'..T('{1} you can make',#canMake)..'|r  ·  '..T('requests close after {1} days',GF.REQUEST_DAYS))
end
-- Guildmates online with GuildForge, you first, with their professions.
function GF.onlineMembers()
  local list={}
  local rosterKnown=next(guildOnline)~=nil
  for who,record in pairs(currentMembers()) do
    local id=nameId(who)
    local isMe=who==key()
    if isMe or (activeSeen[id] and (not rosterKnown or guildOnline[id])) then
      list[#list+1]={who=who,record=record,isMe=isMe,name=isMe and (playerName() or who) or displayName(who)}
    end
  end
  table.sort(list,function(a,b) if a.isMe~=b.isMe then return a.isMe end return a.name<b.name end)
  return list
end
function GF.addLinkCard(ctx,tab,label,info)
  local h=acquire('profHeader')
  h.icon:SetTexture(professionIcons[tab]); h.icon:SetDesaturated(false)
  h.name:SetText(label); h.info:SetText(info)
  h:SetScript('OnClick',function() releaseSearchFocus(); selectTab(tab) end)
  ctx.place(h,36)
  return h
end
-- Cooking, First Aid and Fishing are left out of Home's online list to keep it short.
GF.SECONDARY={Cooking=true,['First Aid']=true,Fishing=true}
function GF.countText(shown,total) return shown==total and tostring(total) or T('{1} of {2}',shown,total) end
function GF.drawHome(ctx)
  local requests=GF.allRequests()
  local canMake,open,mineOpen={},0,0
  for _,r in ipairs(requests) do
    open=open+1
    if r.who==key() then mineOpen=mineOpen+1
    elseif not r.takenBy and GF.canMakeRequest(r) then canMake[#canMake+1]=r end
  end
  local entries=shoppingEntries()
  local plan=GF.supplyPlan(true)
  local missing=0
  for _,line in ipairs(plan.lines) do if line.packed<line.need then missing=missing+1 end end
  GF.addLinkCard(ctx,'Requests',T('Request Board'),T('{1} open',open)..(#canMake>0 and ('  |cffa0a0a0·|r  |cff40ff40'..T('{1} you can make',#canMake)..'|r') or '')..
    (mineOpen>0 and ('  |cffa0a0a0·|r  '..T('{1} yours',mineOpen)) or ''))
  GF.addLinkCard(ctx,'Shopping',T('Shopping List'),#entries==0 and ('|cffa0a0a0'..T('empty')..'|r') or
    (T('{1} recipes',#entries)..'  |cffa0a0a0·|r  '..(plan.unknown>0 and T('Incomplete data') or missing>0 and ('|cffff5a5a'..T('{1} materials still needed',missing)..'|r') or ('|cff40ff40'..T('all gathered')..'|r'))))
  if #canMake>0 and ctx.addSection('home|canmake',T('Requests you can make'),tostring(#canMake)) then
    for i=1,math.min(5,#canMake) do GF.addRequestRow(ctx,canMake[i]) end
    if #canMake>5 then ctx.addNote('|cffa0a0a0'..T('and {1} more on the Request Board',#canMake-5)..'|r',16) end
  end
  local online=GF.onlineMembers()
  if ctx.addSection('home|online',T('Online with GuildForge'),tostring(#online)) then
    for _,m in ipairs(online) do
      local b=acquire('news')
      ctx.nextStripe(b.stripe)
      local profs,first={},nil
      for _,p in ipairs(m.record.professions or {}) do
        if not GF.SECONDARY[p.name] then
          first=first or p.name
          profs[#profs+1]=GF.professionLabel(p.name)..' |cffffd100'..p.rank..'|r'
        end
      end
      b.icon:SetTexture(professionIcons[first or ''] or QUESTION_ICON)
      b.text:SetText((m.isMe and '|cff40ff40' or '|cffffffff')..m.name..'|r'..(#profs>0 and ('   |cffa0a0a0'..table.concat(profs,'  ·  ')..'|r') or ''))
      b.when:SetText(m.isMe and '|cff40ff40'..T('You')..'|r' or '')
      b:SetScript('OnEnter',nil); b:SetScript('OnLeave',nil); b:SetScript('OnClick',nil)
      ctx.place(b,20,8)
    end
  end
  local cds,ready={},0
  for _,cd in ipairs((GF.gatherCooldowns(nil,''))) do if cd.ready then ready=ready+1; cds[#cds+1]=cd end end
  if ready>0 and ctx.addSection('home|cooldowns',T('Cooldowns ready'),tostring(ready)) then
    for _,cd in ipairs(cds) do ctx.addCooldown(cd) end
  end
  local news=GF.newsList()
  if ctx.addSection('home|news',T('Guild news'),#news>0 and tostring(#news) or '') then
    if #news==0 then
      ctx.addNote(T('Skill milestones, newly learned recipes and finished requests show up here as guildmates share them.'),16)
    end
    for i=#news,math.max(1,#news-29),-1 do
      local e=news[i]
      local b=acquire('news')
      ctx.nextStripe(b.stripe)
      b.icon:SetTexture(professionIcons[e.prof or ''] or QUESTION_ICON)
      b.text:SetText(GF.newsText(e))
      b.when:SetText(GF.agoText(math.max(0,now()-(e.t or 0))))
      local info=e.r and recipeInfo[e.prof or ''] and recipeInfo[e.prof][e.r]
      b:SetScript('OnEnter',function(self) if GF.showLinkTooltip(self,info and info.link) then GameTooltip:Show() end end)
      b:SetScript('OnLeave',GameTooltip_Hide)
      b:SetScript('OnClick',function()
        if IsModifiedClick and IsModifiedClick('CHATLINK') then insertChatLink(info and info.link) end
      end)
      ctx.place(b,20,8)
    end
  end
  local guild=(IsInGuild and IsInGuild()) and GetGuildInfo and GetGuildInfo('player')
  headerIcon:SetTexture(professionIcons.Home)
  headerTitle:SetText(type(guild)=='string' and not isSecret(guild) and guild or T('Guild Home'))
  headerSub:SetText(T('{1} online with GuildForge',#online)..'  ·  '..T('{1} open requests',open)..'  ·  '..T('{1} cooldowns ready',ready))
end

update=function()
  if not window or not window:IsShown() then return end
  updatePending=false; sinceUpdate=0
  local term=(searchBox and searchBox:GetText() or ''):lower()
  local searching=term~=''
  GF.releaseAll()
  local y=0
  local stripe=0
  local function place(w,h,x)
    x=x or 0
    w:SetPoint('TOPLEFT',scrollContent,'TOPLEFT',x,-y)
    w:SetWidth(CONTENT_W-x)
    y=y+h
  end
  local function addNote(text,x)
    local n=acquire('note')
    n.text:SetWidth(CONTENT_W-(x or 0)-8)
    n.text:SetText(text)
    local h=math.max(16,math.ceil(n.text:GetStringHeight() or 0)+4)
    n:SetHeight(h)
    place(n,h,x)
  end
  -- Sections start open unless defaultClosed; searching opens everything.
  local function addSection(id,label,extra,defaultClosed)
    local open
    if searching then open=true
    elseif sectionCollapsed[id]==nil then open=not defaultClosed
    else open=not sectionCollapsed[id] end
    local b=acquire('section')
    b.toggle:SetTexture(GF.toggleTexture(open))
    b.label:SetText(label)
    b.extra:SetText(extra or '')
    b:SetScript('OnClick',function()
      releaseSearchFocus()
      sectionCollapsed[id]=open
      update()
    end)
    y=y+4
    place(b,26)
    stripe=0
    return open
  end
  local function nextStripe(texture,alpha)
    stripe=stripe+1
    texture:SetColorTexture(1,1,1,stripe%2==0 and (alpha or .04) or 0)
  end
  local function addCrafter(prof,c,index,clickTabs)
    local b=acquire('crafter')
    nextStripe(b.stripe)
    b.selected:SetShown(selectedCrafter[prof]==c.key)
    GF.setDot(b.dot,c.online)
    b.name:SetText(c.character..(c.isMe and ' |cff40ff40('..T('You')..')|r' or ''))
    b.bar:SetMinMaxValues(0,math.max(1,c.max))
    b.bar:SetValue(c.rank)
    b.bar:SetStatusBarColor(GF.rankColor(c.rank))
    -- Recipes without a skill: the crafter's addon didn't recognize the profession (older version, other language).
    b.bar.text:SetText(c.max>0 and (c.rank..' / '..c.max) or '?')
    b.recipes:SetText(c.recipeCount>0 and T('{1} recipes','|cffffd100'..c.recipeCount..'|r') or ('|cff808080'..T('no recipes')..'|r'))
    b.seen:SetText(c.online and '' or GF.availabilityText(c))
    b:SetScript('OnClick',function()
      releaseSearchFocus()
      selectedCrafter[prof]=(selectedCrafter[prof]~=c.key) and c.key or nil
      if clickTabs then selectTab(prof) else update() end
    end)
    b:SetScript('OnEnter',function(self) GF.showCrafterTooltip(self,prof,c) end)
    b:SetScript('OnLeave',GameTooltip_Hide)
    place(b,20,8)
  end
  local function addCooldown(cd)
    local b=acquire('cooldown')
    nextStripe(b.stripe)
    GF.setDot(b.dot,cd.online)
    b.icon:SetTexture(professionIcons[cd.prof] or QUESTION_ICON)
    b.text:SetText(cd.character..(cd.isMe and ' |cff40ff40('..T('You')..')|r' or '')..'  |cffa0a0a0-|r  |cffffd100'..GF.cooldownLabel(cd.name)..'|r')
    b.status:SetText(cd.ready and ('|cff40ff40'..T('Ready')..'|r') or ('|cffffb040'..T('Ready in {1}',GF.durationText(cd.readyAt-now()))..'|r'))
    b:SetScript('OnEnter',function(self)
      GameTooltip:SetOwner(self,'ANCHOR_RIGHT')
      GameTooltip:AddLine(GF.cooldownLabel(cd.name),1,.82,0)
      GameTooltip:AddLine(cd.character..'  ('..GF.professionLabel(cd.prof)..')',1,1,1)
      GameTooltip:AddLine(T('Reported {1}',GF.updatedLabel(cd.updated)),.6,.6,.6)
      GameTooltip:Show()
    end)
    b:SetScript('OnLeave',GameTooltip_Hide)
    b:SetScript('OnClick',nil)
    place(b,20,8)
  end
  local function addCooldownSection(id,prof)
    local list,ready=GF.gatherCooldowns(prof,term)
    if #list==0 then return end
    if addSection(id,T('Cooldowns'),T('{1} of {2} ready',ready,#list)) then
      for _,cd in ipairs(list) do addCooldown(cd) end
    end
  end
  -- Not known in guild is a plain list: nobody knows these recipes, so there are no reagents to expand.
  local function addUnknown(prof,r)
    local info=r.info or {}
    local b=acquire('recipe')
    nextStripe(b.stripe,.045)
    b.selected:Hide()
    b.icon:SetTexture(GF.recipeIcon(prof,r.info))
    b.name:SetText(GF.recipeLabel(r.name,r.info))
    local level=info.req and (T('Req {1}',info.req)..'  ·  ') or (info.gray and (T('Gray at {1}',info.gray)..'  ·  ')) or ''
    b.crafters:SetText('|cff808080'..level..T(info.source or 'Trainer')..'|r')
    b.mats:SetText('')
    b:SetScript('OnClick',function()
      releaseSearchFocus()
      if IsModifiedClick and IsModifiedClick('CHATLINK') then insertChatLink(info.link) end
    end)
    b:SetScript('OnEnter',function(self)
      if not GF.showLinkTooltip(self,info.link) then
        GameTooltip:SetOwner(self,'ANCHOR_RIGHT')
        GameTooltip:AddLine(r.name,1,.82,0)
      end
      GameTooltip:AddLine(' ')
      GameTooltip:AddLine(T('Nobody in the guild knows this yet'),1,.5,.3)
      if info.req then GameTooltip:AddLine(T('Learn it from a trainer at skill {1}',info.req),.8,.8,.8) end
      GameTooltip:Show()
    end)
    b:SetScript('OnLeave',GameTooltip_Hide)
    place(b,26,8)
  end
  local function addRecipe(prof,r)
    local id=prof..'|'..r.key
    local open=recipeOpen[id]==true
    local b=acquire('recipe')
    nextStripe(b.stripe,.045)
    b.selected:SetShown(open)
    b.icon:SetTexture(GF.recipeIcon(prof,r.info))
    b.name:SetText(GF.recipeLabel(r.name,r.info))
    if #r.crafters>0 then
      local names={}
      for i=1,math.min(2,#r.crafters) do
        local c=r.crafters[i]
        names[#names+1]=c.isMe and '|cff40ff40'..T('You')..'|r' or (c.online and ('|cffffffff'..c.character..'|r') or c.character)
      end
      local more=#r.crafters>2 and (' +'..(#r.crafters-2)) or ''
      b.crafters:SetText('|cffa0a0a0'..table.concat(names,', ')..more..'|r')
    else
      local info=r.info or {}
      b.crafters:SetText('|cff808080'..(info.req and (T('Req {1}',info.req)..'  ·  ') or '')..T(info.source or 'Nobody yet')..'|r')
    end
    b.mats:SetText((r.times or 0)>0 and ('|cff40ff40'..T('Mats ready')..(r.times>1 and (' x'..r.times) or '')..'|r')
      or (r.bop and ('|cff808080'..T('Bind on pickup')..'|r')) or '')
    b:SetScript('OnClick',function()
      releaseSearchFocus()
      if IsModifiedClick and IsModifiedClick('CHATLINK') then insertChatLink(r.info and r.info.link); return end
      recipeOpen[id]=not open
      update()
    end)
    b:SetScript('OnEnter',function(self)
      if not GF.showLinkTooltip(self,r.info and r.info.link) then
        GameTooltip:SetOwner(self,'ANCHOR_RIGHT')
        GameTooltip:AddLine(r.name,1,.82,0)
      end
      GameTooltip:AddLine(' ')
      if #r.crafters>0 then
        GameTooltip:AddLine(#r.crafters==1 and T('Crafted by 1 guildmate') or T('Crafted by {1} guildmates',#r.crafters),.4,.8,1)
      else
        GameTooltip:AddLine(T('Nobody in the guild has shared this recipe yet'),1,.5,.3)
      end
      if r.bop then GameTooltip:AddLine(T("Binds when it's made: only the crafter can use it."),1,.5,.3,true) end
      GameTooltip:AddLine(T('Click for reagents, Shift-click to link'),.6,.6,.6)
      GameTooltip:Show()
    end)
    b:SetScript('OnLeave',GameTooltip_Hide)
    place(b,26,8)
    if not open then return end
    local reagents=r.info and r.info.reagents
    if reagents and #reagents>0 then
      for _,reagent in ipairs(reagents) do
        local rb=acquire('reagent')
        rb.icon:SetTexture(itemIcon(reagent.id) or QUESTION_ICON)
        rb.name:SetText(reagentName(reagent))
        local bags,bank=bagCount(reagent)
        local need=reagent.n or 1
        local color=bags>=need and '|cff40ff40' or '|cffff5a5a'
        rb.count:SetText(color..bags..' / '..need..'|r'..(bank>0 and ('  |cff8fb8ff('..T('+{1} in bank',bank)..')|r') or '')..GF.bankText(reagent))
        rb:SetScript('OnEnter',function(self)
          if reagent.id then
            GameTooltip:SetOwner(self,'ANCHOR_RIGHT'); GameTooltip:SetHyperlink('item:'..reagent.id); GameTooltip:Show()
          end
        end)
        rb:SetScript('OnLeave',GameTooltip_Hide)
        rb:SetScript('OnClick',function()
          if reagent.id and IsModifiedClick and IsModifiedClick('CHATLINK') then insertChatLink('i'..reagent.id) end
        end)
        place(rb,19,56)
      end
    else
      addNote('|cff808080'..T('Reagents not received yet. They arrive from a crafter who knows this recipe the next time one is online.')..'|r',56)
    end
    if #r.crafters>0 then
      local list={}
      for _,c in ipairs(r.crafters) do
        list[#list+1]=(c.isMe and '|cff40ff40'..T('You')..'|r' or (c.online and ('|cffffffff'..c.character..'|r') or ('|cff909090'..c.character..'|r')))..' |cff808080('..c.rank..')|r'
      end
      addNote('|cffffd100'..T('Crafted by:')..'|r '..table.concat(list,', '),56)
    end
    local a=acquire('actions')
    local target=not r.bop and GF.craftTarget(r)
    if r.bop and not r.mine then
      a.b1:SetText(T('Bind on pickup')); a.b1:Disable(); GF.fitButton(a.b1)
    elseif target then
      a.b1:SetText(T('Ask {1}',target.character)); a.b1:Enable(); GF.fitButton(a.b1)
    else
      a.b1:SetText(r.mine and T('You know this') or (#r.crafters>0 and T('No crafter online') or T('No crafter yet'))); a.b1:Disable(); GF.fitButton(a.b1)
    end
    a.b1:SetScript('OnClick',function() releaseSearchFocus(); GF.requestCraft(r,target) end)
    a.b2:SetText(T('Add to list')); a.b2:Enable(); a.b2:Show(); GF.fitButton(a.b2)
    a.b2:SetScript('OnClick',function() releaseSearchFocus(); changeShopping(prof,r.key,1); update() end)
    local onList=GuildForgeDB.shopping[GF.shoppingKey(prof,r.key)]
    if r.mine or r.bop or not craftable[prof] then a.b3:Hide()
    else
      a.b3:SetText(T('Request')); a.b3:Enable(); a.b3:Show(); GF.fitButton(a.b3)
      a.b3:SetScript('OnClick',function() releaseSearchFocus(); GF.askRequest(prof,r.key,onList or 1) end)
      a.b3:SetScript('OnEnter',function(self)
        GameTooltip:SetOwner(self,'ANCHOR_RIGHT'); GameTooltip:AddLine(T('Post to the request board'),1,.82,0)
        GameTooltip:AddLine(T('Guildmates who can make it see it on their Request Board and in chat, even when nobody is online right now.'),.85,.85,.85,true)
        GameTooltip:Show()
      end)
      a.b3:SetScript('OnLeave',GameTooltip_Hide)
    end
    a.text:SetText(onList and T('On your shopping list: {1}',onList) or (r.bop and not r.mine and T("Only its crafters can use it: it can't be traded.")) or '')
    place(a,28,56)
    -- Guild bank: ask for what your bags are missing, for as many as are on your shopping list (or one),
    -- or have it mailed straight to the crafter as a craft order.
    if reagents and #reagents>0 and GF.bankAPI() then
      local qty=onList or 1
      local items=GF.bankMissing(GF.recipeNeeds(r.info,qty))
      local full=not items and (qty>1 and T('Your bags already hold the materials for {1}',qty) or T('Your bags already hold the materials'))
      local ba=acquire('bankActions')
      GF.setBankButton(ba.b1,T('Get mats from guild bank'),items,full,function() GF.bankRequest(items,T('for {1}× {2}',qty,r.name)); update() end)
      if r.mine or r.bop then ba.b2:Hide()
      else
        GF.setBankButton(ba.b2,T('Craft order via guild bank'),items,full or (not target and T('No crafter online to take the order')),
          function() GF.craftOrder(r,target,qty); update() end)
      end
      ba.text:SetText(qty>1 and T('For {1}, from your shopping list',qty) or '')
      place(ba,28,56)
    end
    y=y+4
  end

  local ctx={place=place,addNote=addNote,addSection=addSection,nextStripe=nextStripe,addCooldown=addCooldown,term=term}
  local selected=selectedTab
  -- Searching from Home searches everything, like the All tab.
  if selected=='Home' and searching then selected='All' end
  sortButton:SetShown(not specialTabs[selected] or (selected=='All' and searching))
  sortButton:SetText(GuildForgeDB.ui.sortAZ and T('Sort: A-Z') or T('Sort: skill'))
  GF.fitButton(sortButton,96)
  if selected=='Home' then GF.drawHome(ctx)
  elseif selected=='Requests' then GF.drawRequests(ctx)
  elseif selected=='All' then
    local totalCrafters,totalRecipes=0,0
    addCooldownSection('all|cooldowns',nil)
    local any=false
    local overview=not searching and GF.professionOverview()
    for _,prof in ipairs(professions) do
      local d=overview and overview[prof] or GF.professionData(prof,term)
      totalCrafters=totalCrafters+d.crafterCount; totalRecipes=totalRecipes+d.recipeCount
      local profMatch=searching and (found(prof,term) or found(GF.professionLabel(prof),term))
      if not searching or profMatch or #d.fc>0 or #d.fr>0 then
        any=true
        local h=acquire('profHeader')
        h.icon:SetTexture(professionIcons[prof])
        h.name:SetText(GF.professionLabel(prof))
        local info=T('{1} crafters',d.crafterCount)
        if d.recipeCount>0 then info=info..'  |cffa0a0a0·|r  '..T('{1} recipes',d.recipeCount) end
        if d.top then info=info..'  |cffa0a0a0·|r  '..T('Top: {1}','|cffffd100'..d.top.character..'|r ('..d.top.rank..')') end
        h.info:SetText(info)
        h.icon:SetDesaturated(d.crafterCount==0)
        h:SetScript('OnClick',function() releaseSearchFocus(); selectTab(prof) end)
        y=y+2
        place(h,34)
        if searching then
          stripe=0
          for i,c in ipairs(d.fc) do addCrafter(prof,c,i,true) end
          stripe=0
          for _,r in ipairs(d.fr) do addRecipe(prof,r) end
          for _,r in ipairs(d.bop) do addRecipe(prof,r) end
          y=y+6
        end
      end
    end
    if not any then addNote(T('No matching professions, guild members, recipes, or reagents.'),8) end
    headerIcon:SetTexture(professionIcons.All)
    headerTitle:SetText(T('Guild Professions'))
    headerSub:SetText(T('{1} crafter entries',totalCrafters)..'  ·  '..T('{1} recipes shared',totalRecipes)..'  ·  '..T('{1} online with GuildForge',#activeUsers()))
  elseif selected=='Shopping' then
    local plan=GF.supplyPlan()
    local tabs=acquire('listTabs')
    for slot,b in ipairs(tabs.cards) do
      local active=plan.slot==slot
      local summary=active and plan or GF.supplyPlan(true,slot)
      b.bg:SetColorTexture(active and .32 or .09,active and .22 or .08,.06,.86)
      b.title:SetText((active and '|cffffd100' or '|cffcebea5')..slot..'   '..summary.title..'|r')
      b.status:SetText(summary.recipes==0 and T('empty') or T('{1}/{2} crafts ready',summary.ready,summary.totalCrafts))
      b.progress:SetMinMaxValues(0,math.max(1,summary.totalCrafts))
      b.progress:SetValue(summary.ready)
      b.progress:SetStatusBarColor(.27,.84,.49)
      b:SetScript('OnEnter',function(self)
        GameTooltip:SetOwner(self,'ANCHOR_RIGHT')
        GameTooltip:AddLine(summary.title,1,.82,0)
        GameTooltip:AddLine(T('{1} recipes',summary.recipes),1,1,1)
        GameTooltip:AddLine(T('{1} of {2} in bags',summary.packed,summary.need),.65,.85,1)
        GameTooltip:Show()
      end)
      b:SetScript('OnLeave',GameTooltip_Hide)
      b:SetScript('OnClick',function() GF.switchList(slot); searchBox:SetText(''); update() end)
    end
    place(tabs,64,4)
    local kit=acquire('kit')
    local saved=GuildForgeDB.kits[plan.slot]
    kit.save:SetText(saved and T('Replace kit') or T('Save kit'))
    kit.undo:SetText(T('Undo'))
    kit.review:SetText(T('Review in GuildHold'))
    kit.review:SetShown(GuildBankToonsAPI and type(GuildBankToonsAPI.OpenSupplies)=='function' or false)
    if plan.recipes>0 then kit.save:Enable() else kit.save:Disable() end
    if GF.kitUndo and GF.kitUndo[plan.slot] then kit.undo:Enable() else kit.undo:Disable() end
    for _,b in ipairs(kit.scale) do if saved then b:Enable() else b:Disable() end end
    place(kit,28,8)
    addNote(T('Save a base kit, then replace this list with 1, 2, 5 or 10 batches.'),12)
    local meter=acquire('matMeter')
    meter.title:SetText('|cff58db83'..T('{1} of {2} in bags',plan.packed,plan.need)..'|r')
    meter.info:SetText(T('{1} to withdraw · {2} requested · {3} left','|cff67bcff'..plan.bank..'|r','|cffc293ff'..plan.pending..'|r','|cffff994a'..plan.short..'|r'))
    local x=0
    for i,n in ipairs({plan.packed,plan.bank,plan.pending,plan.short}) do
      local w=n*622/math.max(1,plan.need)
      local strip=meter.segments[i]
      strip:ClearAllPoints(); strip:SetPoint('BOTTOMLEFT',2+x,5); strip:SetWidth(math.max(.1,w)); strip:SetShown(w>0)
      x=x+w
    end
    place(meter,40,8)
    local entries={}
    for _,e in ipairs(shoppingEntries()) do
      if not searching or found(e.name,term) or found(e.prof,term) or found(GF.professionLabel(e.prof),term) then entries[#entries+1]=e end
    end
    addNote(T('Click a recipe to prioritize it. Shift + or − changes five. Rename with /gf list 1 Name.'),12)
    if addSection('shop|recipes',T('Recipes to craft'),T('{1} recipes',#entries)) then
      if #entries==0 then addNote(T('Your shopping list is empty. Expand any recipe and click "{1}".',T('Add to list')),16) end
      for _,e in ipairs(entries) do
        local b=acquire('shopItem')
        nextStripe(b.stripe,.045)
        b.icon:SetTexture(GF.recipeIcon(e.prof,e.info))
        b.name:SetText((e.first and '|cffffd100> |r' or '')..GF.recipeLabel(e.name,e.info))
        b.prof:SetText(GF.professionLabel(e.prof))
        local times=plan.crafts[GF.shoppingKey(e.prof,e.key)]
        b.status:SetText(times==nil and ('|cff808080'..T('Reagents unknown')..'|r') or (times>=e.qty and ('|cff40ff40'..T('Mats ready')..'|r') or (times>0 and ('|cffffd100'..times..' / '..e.qty..'|r') or ('|cffff5a5a'..T('Missing mats')..'|r'))))
        b.qty:SetText('x'..e.qty)
        b.minus:SetScript('OnClick',function() changeShopping(e.prof,e.key,IsShiftKeyDown and IsShiftKeyDown() and -5 or -1); update() end)
        b.plus:SetScript('OnClick',function() changeShopping(e.prof,e.key,IsShiftKeyDown and IsShiftKeyDown() and 5 or 1); update() end)
        b.remove:SetScript('OnClick',function() changeShopping(e.prof,e.key,-e.qty); update() end)
        b:SetScript('OnEnter',function(self) if GF.showLinkTooltip(self,e.info and e.info.link) then GameTooltip:Show() end end)
        b:SetScript('OnLeave',GameTooltip_Hide)
        b:SetScript('OnClick',function()
          if IsModifiedClick and IsModifiedClick('CHATLINK') then insertChatLink(e.info and e.info.link)
          else GF.togglePriority(e.prof,e.key); update() end
        end)
        place(b,26,8)
      end
    end
    if plan.recipes>0 then
      if addSection('shop|plan',T('Supply plan'),T('{1} of {2} in bags',plan.packed,plan.need)) then
        if plan.unknown>0 then
          addNote('|cffffb347'..T('{1} recipes have incomplete materials. Totals cover known items only.',plan.unknown)..'|r',16)
        end
        local a=acquire('actions')
        a.b1:SetText(GuildForgeDB.usePersonalBank and T('Count bags only') or T('Include my bank'))
        a.b1:Enable(); GF.fitButton(a.b1)
        a.b1:SetScript('OnClick',function()
          GuildForgeDB.usePersonalBank=not GuildForgeDB.usePersonalBank
          requestUpdate(); update()
        end)
        a.b2:Hide(); a.b3:Hide()
        a.text:SetText('')
        place(a,28,8)
        for _,line in ipairs(plan.lines) do
          if line.packed<line.need then
            addNote(T('{1}  ·  withdraw {2}  ·  requested {3}  ·  still need {4}',line.name,line.bank,line.pending,line.short),16)
          end
        end
        if plan.bundles then
          for _,bundle in ipairs(plan.bundles) do
            addNote('|cff8fb8ff'..T('Request from {1}',bundle.label or bundle.bank)..'|r  '..GF.itemCounts(bundle.items),16)
          end
          if next(plan.missing) then addNote('|cffffb347'..T('Gather elsewhere')..'|r  '..GF.itemCounts(plan.missing),16) end
        end
      end
    end
    local _,order=GF.shoppingNeeds()
    local missing=0
    for _,n in ipairs(order) do if bagCount(n.reagent)<n.need then missing=missing+1 end end
    if addSection('shop|mats',T('Materials'),plan.unknown>0 and T('Incomplete data') or missing==0 and (#order>0 and ('|cff40ff40'..T('All gathered')..'|r') or '') or ('|cffff5a5a'..T('{1} still needed',missing)..'|r')) then
      if #order==0 then addNote(T('Materials for the recipes on your list will appear here.'),16) end
      for _,n in ipairs(order) do
        local reagent=n.reagent
        local rb=acquire('reagent')
        rb.icon:SetTexture(itemIcon(reagent.id) or QUESTION_ICON)
        rb.name:SetText(reagentName(reagent))
        local bags,bank=bagCount(reagent)
        local text
        if bags>=n.need then text='|cff40ff40'..bags..' / '..n.need..'  '..T('done')..'|r'
        else text='|cffff5a5a'..bags..' / '..n.need..'  '..T('need {1} more',n.need-bags)..'|r' end
        if bank>0 then text=text..'  |cff8fb8ff('..T('+{1} in bank',bank)..')|r' end
        rb.count:SetText(text..GF.bankText(reagent))
        rb:SetScript('OnEnter',function(self)
          if reagent.id then GameTooltip:SetOwner(self,'ANCHOR_RIGHT'); GameTooltip:SetHyperlink('item:'..reagent.id); GameTooltip:Show() end
        end)
        rb:SetScript('OnLeave',GameTooltip_Hide)
        rb:SetScript('OnClick',function()
          if reagent.id and IsModifiedClick and IsModifiedClick('CHATLINK') then insertChatLink('i'..reagent.id) end
        end)
        place(rb,19,24)
      end
    end
    if #order>0 and GF.bankAPI() then
      y=y+6
      local items=next(plan.ask) and plan.ask
      local reason=not items and T('Known materials are covered by bags, selected bank stock or active requests')
      if plan.bundles and #plan.bundles==0 then reason=T('The guild bank has none of these right now') end
      local names={}
      for _,e in ipairs(shoppingEntries()) do names[#names+1]=e.qty..'× '..e.name end
      local note=T('for {1}',table.concat(names,', '))
      if #note>100 then note=T('for {1} recipes on my shopping list',#names) end
      local ba=acquire('bankActions')
      GF.setBankButton(ba.b1,T('Get mats from guild bank'),items,reason,
        function()
          local fresh=GF.supplyPlan()
          if GF.samePlan(plan,fresh) then GF.bankRequest(items,note)
          else log(T('Materials changed. Review the updated plan.'),true) end
          update()
        end)
      ba.b2:Hide(); ba.text:SetText(T('Uses the supply plan'))
      place(ba,28,8)
    end
    if #shoppingEntries()>0 then
      y=y+6
      local a=acquire('actions')
      a.b1:SetText(T('Clear list')); a.b1:Enable(); GF.fitButton(a.b1)
      a.b1:SetScript('OnClick',function() releaseSearchFocus(); GF.clearList(); update() end)
      a.b2:Hide(); a.b3:Hide()
      a.text:SetText(T('Item tooltips also show what you still need.'))
      place(a,28,8)
    elseif GuildForgeDB.clearedLists[GuildForgeDB.shoppingSlot] then
      local a=acquire('actions')
      a.b1:SetText(T('Undo clear')); a.b1:Enable(); GF.fitButton(a.b1)
      a.b1:SetScript('OnClick',function() GF.restoreList(); update() end)
      a.b2:Hide(); a.b3:Hide(); a.text:SetText('')
      place(a,28,8)
    end
    headerIcon:SetTexture(professionIcons.Shopping)
    headerTitle:SetText(T('Shopping List'))
    headerSub:SetText(T('{1} recipes',#shoppingEntries())..'  ·  '..T('{1} materials',#order)..'  ·  '..(plan.unknown>0 and T('Incomplete data') or missing>0 and ('|cffff5a5a'..T('{1} still needed',missing)..'|r') or ('|cff40ff40'..T('nothing missing')..'|r')))
  else
    local prof=selected
    local d=GF.professionData(prof,term)
    if addSection(prof..'|crafters',T('Crafters'),GF.countText(#d.fc,#d.crafters)) then
      if #d.fc==0 then addNote(T('No guildmates have shared {1} yet.',GF.professionLabel(prof)),16) end
      for i,c in ipairs(d.fc) do addCrafter(prof,c,i,false) end
    end
    addCooldownSection(prof..'|cooldowns',prof)
    if craftable[prof] or #d.recipes>0 then
      local extra=GF.countText(#d.fr,#d.recipes-d.bopTotal)
      if d.filterName then extra=T('{1} only','|cffffd100'..d.filterName..'|r')..'  ·  '..extra end
      if addSection(prof..'|recipes',T('Recipes'),extra) then
        if #d.fr==0 then
          addNote(#d.recipes==0 and T('No recipes shared yet. Open the profession window on a character that knows it.') or T('No recipes match the current filters.'),16)
        end
        for _,r in ipairs(d.fr) do addRecipe(prof,r) end
      end
    end
    if d.bopTotal>0 then
      if addSection(prof..'|bop',T('Bind on pickup (crafter only)'),GF.countText(#d.bop,d.bopTotal),true) then
        addNote(T("These bind when they're made, so only the crafter can use them. Guildmates can't make them for you."),16)
        if #d.bop==0 then addNote(T('No recipes match the current filters.'),16) end
        for _,r in ipairs(d.bop) do addRecipe(prof,r) end
      end
    end
    if craftable[prof] and not d.filter then
      if addSection(prof..'|unknown',T('Not known in guild'),GF.countText(#d.unknown,d.unknownTotal),true) then
        if d.unknownTotal==0 then
          addNote(T('Visit a {1} trainer (or open the profession on Forever) to list recipes nobody in the guild knows yet.',GF.professionLabel(prof)),16)
        end
        for _,r in ipairs(d.unknown) do addUnknown(prof,r) end
      end
    end
    headerIcon:SetTexture(professionIcons[prof])
    headerTitle:SetText(GF.professionLabel(prof))
    local sub=T('{1} crafters',#d.crafters)..'  ·  '..T('{1} recipes',#d.recipes)
    if craftable[prof] and d.ready>0 then sub=sub..'  ·  |cff40ff40'..T('{1} you can craft now',d.ready)..'|r' end
    if d.filterName then sub=sub..'  ·  '..T('showing {1} (click again to clear)','|cffffd100'..d.filterName..'|r') end
    headerSub:SetText(sub)
  end
  scrollContent:SetHeight(math.max(100,y+10))
  for _,t in ipairs(tabs) do
    t:SetChecked(t.name==selectedTab)
    if not specialTabs[t.name] then t:GetNormalTexture():SetDesaturated(not GF.hasProfession(t.name)) end
  end
  local guild=(IsInGuild and IsInGuild()) and (GetGuildInfo and GetGuildInfo('player') or T('In guild')) or T('Not in guild')
  local queued=GF.queuedCount()>0 and ('  |cffa0a0a0·  '..T('sharing {1} messages',GF.queuedCount())..'|r') or ''
  local newer=GF.newestVersion and ('  |cffa0a0a0·|r  |cff40ff40'..T('GuildForge {1} is available',GF.newestVersion)..'|r') or ''
  status:SetText('|cffffd100'..guild..'|r'..queued..newer)
end

selectTab=function(name)
  selectedTab=name
  if GuildForgeDB then GuildForgeDB.ui.tab=name end
  if scrollFrame then scrollFrame:SetVerticalScroll(0) end
  update()
end

local function makeTab(index,name)
  local t=CreateFrame('CheckButton',nil,window)
  t.name=name
  t:SetSize(32,32)
  t:SetPoint('TOPLEFT',window,'TOPRIGHT',-6,-26-(index-1)*32)
  local bg=t:CreateTexture(nil,'BACKGROUND')
  bg:SetTexture('Interface\\SpellBook\\SpellBook-SkillLineTab'); bg:SetSize(64,64); bg:SetPoint('TOPLEFT',-3,11)
  t:SetNormalTexture(professionIcons[name])
  t:SetHighlightTexture('Interface\\Buttons\\ButtonHilight-Square','ADD')
  t:SetCheckedTexture('Interface\\Buttons\\CheckButtonHilight')
  t:GetCheckedTexture():SetBlendMode('ADD')
  -- A search left in the box would turn Home and All into search results, so a new tab starts clear.
  t:SetScript('OnClick',function()
    releaseSearchFocus()
    if searchBox and searchBox:GetText()~='' then searchBox:SetText('') end
    selectTab(name)
  end)
  t:SetScript('OnEnter',function(self)
    GameTooltip:SetOwner(self,'ANCHOR_RIGHT')
    GameTooltip:AddLine(specialTabs[name] or GF.professionLabel(name),1,.82,0)
    if name=='Requests' then
      local n=GF.requestsYouCanMake()
      GameTooltip:AddLine(n>0 and T('{1} you can make',n) or T('What guildmates need crafted'),.85,.85,.85)
    end
    if not specialTabs[name] and not GF.hasProfession(name) then GameTooltip:AddLine(T('No guildmates recorded yet'),.6,.6,.6) end
    GameTooltip:Show()
  end)
  t:SetScript('OnLeave',GameTooltip_Hide)
  tabs[#tabs+1]=t
end

local function setScale(value)
  value=math.max(.7,math.min(1.4,math.floor(value*20+.5)/20))
  GuildForgeDB.settings.scale=value
  if window then window:SetScale(value) end
  return value
end
function GF.makeSettingsPanel(f,inset)
  local panel=CreateFrame('Frame',nil,f,BACKDROP_TEMPLATE)
  panel:SetPoint('TOPLEFT',inset,'TOPLEFT'); panel:SetPoint('BOTTOMRIGHT',inset,'BOTTOMRIGHT')
  -- A higher strata keeps list rows from drawing through the panel when the window is raised or rows are rebuilt.
  panel:SetFrameStrata('FULLSCREEN_DIALOG'); skin(panel,1)
  local backing=panel:CreateTexture(nil,'BACKGROUND',nil,-8)
  backing:SetPoint('TOPLEFT',3,-3); backing:SetPoint('BOTTOMRIGHT',-3,3); backing:SetColorTexture(.07,.05,.035,1)
  panel:EnableMouse(true); panel:Hide()
  -- Swallow the wheel so the list underneath doesn't scroll while settings are open.
  panel:EnableMouseWheel(true); panel:SetScript('OnMouseWheel',function() end)
  local title=panel:CreateFontString(nil,'OVERLAY','GameFontNormalLarge'); title:SetPoint('TOPLEFT',18,-16); title:SetText(T('Settings'))
  local y=-50
  local checks={}
  local function check(label,hint,get,set)
    local c=CreateFrame('CheckButton',nil,panel,'UICheckButtonTemplate')
    c:SetSize(26,26); c:SetPoint('TOPLEFT',16,y)
    local text=panel:CreateFontString(nil,'OVERLAY','GameFontHighlight'); text:SetPoint('LEFT',c,'RIGHT',4,1); text:SetText(label)
    local sub=panel:CreateFontString(nil,'OVERLAY','GameFontDisableSmall'); sub:SetPoint('TOPLEFT',text,'BOTTOMLEFT',0,-2)
    sub:SetPoint('RIGHT',panel,'RIGHT',-18,0); sub:SetJustifyH('LEFT'); sub:SetText(hint)
    c.get=get
    c:SetScript('OnClick',function(self) set(self:GetChecked() and true or false); requestUpdate() end)
    checks[#checks+1]=c
    y=y-44
  end
  check(T('Show minimap button'),T('Left-click opens GuildForge, right-click syncs. Also /guildforge minimap.'),
    function() return not GuildForgeDB.minimap.hide end,
    function(v) GuildForgeDB.minimap.hide=not v; if minimapButton then minimapButton:SetShown(v) end end)
  check(T('Show GuildForge info in item tooltips'),T('Who crafts an item, which recipes use it, and shopping-list needs.'),
    function() return GuildForgeDB.settings.tooltips end,
    function(v) GuildForgeDB.settings.tooltips=v end)
  check(T('Sync with the guild when you log in'),T('Sends your professions and asks guildmates for changed recipe lists.'),
    function() return GuildForgeDB.settings.syncOnLogin end,
    function(v) GuildForgeDB.settings.syncOnLogin=v end)
  check(T('Quiet mode'),T('Hide routine chat messages such as scans and sync notices.'),
    function() return GuildForgeDB.settings.quiet end,
    function(v) GuildForgeDB.settings.quiet=v end)

  local scaleLabel=panel:CreateFontString(nil,'OVERLAY','GameFontHighlight'); scaleLabel:SetPoint('TOPLEFT',22,y-6); scaleLabel:SetText(T('Window scale'))
  local minus=smallButton(panel,'-',26); minus:SetPoint('LEFT',scaleLabel,'RIGHT',14,0)
  local value=panel:CreateFontString(nil,'OVERLAY','GameFontNormal'); value:SetPoint('LEFT',minus,'RIGHT',8,0); value:SetWidth(44)
  local plus=smallButton(panel,'+',26); plus:SetPoint('LEFT',value,'RIGHT',8,0)
  local function showScale() value:SetText(math.floor(GuildForgeDB.settings.scale*100+.5)..'%') end
  minus:SetScript('OnClick',function() setScale(GuildForgeDB.settings.scale-.05); showScale() end)
  plus:SetScript('OnClick',function() setScale(GuildForgeDB.settings.scale+.05); showScale() end)
  y=y-48

  local push=smallButton(panel,T('Re-share all my recipes'),180); push:SetPoint('TOPLEFT',22,y); GF.fitButton(push,180)
  push:SetScript('OnClick',GF.doPush)
  local pushHint=panel:CreateFontString(nil,'OVERLAY','GameFontDisableSmall'); pushHint:SetPoint('LEFT',push,'RIGHT',10,0)
  GF.hintBeside(pushHint,panel); pushHint:SetText(T('Normal syncs only send lists that changed; use this if someone is missing yours.'))
  y=y-36
  local clear=smallButton(panel,T('Clear my data'),180); clear:SetPoint('TOPLEFT',22,y); GF.fitButton(clear,180)
  clear:SetScript('OnClick',function() StaticPopup_Show('GUILDFORGE_CLEAR') end)
  local clearHint=panel:CreateFontString(nil,'OVERLAY','GameFontDisableSmall'); clearHint:SetPoint('LEFT',clear,'RIGHT',10,0)
  GF.hintBeside(clearHint,panel); clearHint:SetText(T('Forget what you have received from guildmates and download it again fresh.'))
  y=y-36
  local logButton=smallButton(panel,T('Message log'),180); logButton:SetPoint('TOPLEFT',22,y); GF.fitButton(logButton,180)
  logButton:SetScript('OnClick',function() GF.openLog() end)
  local logHint=panel:CreateFontString(nil,'OVERLAY','GameFontDisableSmall'); logHint:SetPoint('LEFT',logButton,'RIGHT',10,0)
  GF.hintBeside(logHint,panel); logHint:SetText(T('Every GuildForge message as it is sent and received, with a copy button for bug reports.'))
  local done=smallButton(panel,T('Done'),90); done:SetPoint('BOTTOMRIGHT',-16,14); GF.fitButton(done,90)
  local welcome=smallButton(panel,T('Show welcome'),120); welcome:SetPoint('RIGHT',done,'LEFT',-8,0); GF.fitButton(welcome,120)
  welcome:SetScript('OnClick',function() panel:Hide(); GF.openWelcome() end)
  local version=panel:CreateFontString(nil,'OVERLAY','GameFontDisableSmall'); version:SetPoint('BOTTOMLEFT',22,20)
  version:SetText('GuildForge v'..VERSION)
  done:SetScript('OnClick',function() panel:Hide() end)
  panel:SetScript('OnShow',function()
    for _,c in ipairs(checks) do c:SetChecked(c.get()) end
    showScale()
  end)
  return panel
end

-- Message log: a header for bug reports, then every line GF.note kept.
function GF.logReport()
  local iface=GetBuildInfo and select(4,GetBuildInfo())
  local lines={'GuildForge v'..VERSION..' message log, '..((date and date('%Y-%m-%d %H:%M')) or ''),
    string.format('client: %s (interface %s); you: %s; guild: %s',GF.forever and 'WoW Forever' or 'Classic Era',GF.plainText(iface),key(),GF.plainText(GF.guildBucketKey())),
    string.format('messages sent: %d; recipe messages sent: %d; syncs received: %d; queued: %d; held: %s',sent,recipeSent,received,GF.queuedCount(),tostring(GF.held==true)),
    ''}
  for _,line in ipairs(GF.trace) do lines[#lines+1]=line end
  return table.concat(lines,'\n')
end
-- WoW reads '|' in text as a formatting code, so the window shows it as '¦'.
function GF.logText(text) return (text:gsub('|','¦')) end
function GF.openLog()
  local f=GF.logWindow
  if not f then
    f=CreateFrame('Frame','GuildForgeLogWindow',UIParent,BACKDROP_TEMPLATE)
    GF.logWindow=f
    f.since,f.stick,f.copying,f.text=0,false,false,''
    f:SetSize(660,440); f:SetPoint('CENTER',60,-30); f:SetFrameStrata('DIALOG'); f:SetToplevel(true)
    f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag('LeftButton'); f:SetClampedToScreen(true)
    f:SetScript('OnDragStart',f.StartMoving); f:SetScript('OnDragStop',f.StopMovingOrSizing)
    if f.SetBackdrop then
      f:SetBackdrop({bgFile='Interface\\DialogFrame\\UI-DialogBox-Background',edgeFile='Interface\\DialogFrame\\UI-DialogBox-Border',tile=true,tileSize=32,edgeSize=32,insets={left=11,right=12,top=12,bottom=11}})
    end
    local backing=f:CreateTexture(nil,'BACKGROUND',nil,-8)
    backing:SetPoint('TOPLEFT',11,-12); backing:SetPoint('BOTTOMRIGHT',-12,11); backing:SetColorTexture(.07,.05,.035,1)
    tinsert(UISpecialFrames,'GuildForgeLogWindow')
    local title=f:CreateFontString(nil,'OVERLAY','GameFontNormalLarge'); title:SetPoint('TOPLEFT',24,-22); title:SetText('GuildForge Message Log')
    local sub=f:CreateFontString(nil,'OVERLAY','GameFontDisableSmall'); sub:SetPoint('LEFT',title,'RIGHT',12,-1)
    sub:SetText('Live: everything GuildForge sends and receives. ¦ stands for |.')
    local close=CreateFrame('Button',nil,f,'UIPanelCloseButton'); close:SetPoint('TOPRIGHT',-6,-6)
    local scroll=CreateFrame('ScrollFrame','GuildForgeLogScroll',f,'UIPanelScrollFrameTemplate')
    scroll:SetPoint('TOPLEFT',24,-52); scroll:SetPoint('BOTTOMRIGHT',-42,52)
    local edit=CreateFrame('EditBox',nil,scroll)
    edit:SetMultiLine(true); edit:SetAutoFocus(false); edit:SetFontObject(ChatFontNormal); edit:SetWidth(590)
    edit:SetScript('OnEscapePressed',function(self) self:ClearFocus() end)
    -- Read-only: anything typed is put back.
    edit:SetScript('OnTextChanged',function(self,userInput) if userInput then self:SetText(f.text or '') end end)
    -- Leaving the copy view goes back to the live log.
    edit:SetScript('OnEditFocusLost',function() if f.copying then f.copying=false; f.hint:SetText(''); GF.logDirty=true end end)
    scroll:SetScrollChild(edit)
    local copy=smallButton(f,'Copy',100); copy:SetPoint('BOTTOMLEFT',24,20)
    copy:SetScript('OnClick',function()
      f.copying=true
      f.text='```\n'..GF.logText(GF.logReport())..'\n```'
      edit:SetText(f.text); edit:SetFocus(); edit:HighlightText()
      f.hint:SetText('Press Ctrl+C (Cmd+C on a Mac) to copy, then paste it into Discord or a GitHub issue.')
    end)
    local clear=smallButton(f,'Clear',80); clear:SetPoint('LEFT',copy,'RIGHT',8,0)
    clear:SetScript('OnClick',function() wipe(GF.trace); f.copying=false; f.hint:SetText(''); GF.logDirty=true end)
    f.hint=f:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall'); f.hint:SetPoint('LEFT',clear,'RIGHT',12,0)
    f:SetScript('OnUpdate',function(self,elapsed)
      if self.stick then self.stick=nil; scroll:SetVerticalScroll(scroll:GetVerticalScrollRange() or 0) end
      self.since=self.since+elapsed
      if self.copying or not GF.logDirty or self.since<0.25 then return end
      self.since=0; GF.logDirty=false
      -- Follow new lines while scrolled to the bottom; stay put while reading further up.
      self.stick=(scroll:GetVerticalScroll() or 0)>=(scroll:GetVerticalScrollRange() or 0)-4
      self.text=GF.logText(table.concat(GF.trace,'\n'))
      edit:SetText(self.text)
    end)
  end
  GF.logDirty=true; f.copying=false; f.hint:SetText('')
  f:Show()
end

local function makeWindow()
  local f=CreateFrame('Frame','GuildForgeWindow',UIParent,BACKDROP_TEMPLATE)
  window=f
  f:SetSize(720,560); f:SetPoint('CENTER'); f:SetFrameStrata('DIALOG'); f:SetToplevel(true)
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag('LeftButton'); f:SetClampedToScreen(true)
  f:SetScript('OnDragStart',f.StartMoving); f:SetScript('OnDragStop',f.StopMovingOrSizing)
  f:SetScale(GuildForgeDB.settings.scale or 1)
  if f.SetBackdrop then
    f:SetBackdrop({bgFile='Interface\\DialogFrame\\UI-DialogBox-Background',edgeFile='Interface\\DialogFrame\\UI-DialogBox-Border',tile=true,tileSize=32,edgeSize=32,insets={left=11,right=12,top=12,bottom=11}})
  end
  local tint=f:CreateTexture(nil,'BACKGROUND',nil,1)
  tint:SetPoint('TOPLEFT',11,-12); tint:SetPoint('BOTTOMRIGHT',-12,11); tint:SetColorTexture(.16,.11,.06,.55)
  tinsert(UISpecialFrames,'GuildForgeWindow')

  local banner=f:CreateTexture(nil,'ARTWORK')
  banner:SetTexture('Interface\\DialogFrame\\UI-DialogBox-Header'); banner:SetSize(320,64); banner:SetPoint('TOP',0,12)
  local title=f:CreateFontString(nil,'OVERLAY','GameFontNormal')
  title:SetPoint('TOP',banner,'TOP',0,-14); title:SetText('GuildForge')
  local close=CreateFrame('Button',nil,f,'UIPanelCloseButton')
  close:SetPoint('TOPRIGHT',-6,-6)

  local function button(label,width,anchor,fn)
    local b=CreateFrame('Button',nil,f,'UIPanelButtonTemplate')
    b:SetSize(width,22); b:SetPoint(unpack(anchor)); b:SetText(label)
    b:SetScript('OnClick',function(...) releaseSearchFocus(); fn(...) end)
    return b
  end
  local sync=button(T('Sync'),70,{'TOPLEFT',22,-36},GF.syncNow)
  GF.fitButton(sync,70)
  sync:SetScript('OnEnter',function(self)
    GameTooltip:SetOwner(self,'ANCHOR_RIGHT'); GameTooltip:AddLine(T('Sync'),1,.82,0)
    GameTooltip:AddLine(T('Share your professions and ask the guild for anything new. This also happens on its own when you log in.'),.85,.85,.85,true)
    GameTooltip:Show()
  end)
  sync:SetScript('OnLeave',GameTooltip_Hide)
  local gear=CreateFrame('Button',nil,f)
  gear:SetSize(22,22); gear:SetPoint('LEFT',sync,'RIGHT',8,0)
  gear:SetNormalTexture('Interface\\Icons\\INV_Misc_Gear_01')
  gear:SetHighlightTexture('Interface\\Buttons\\ButtonHilight-Square','ADD')
  gear:SetScript('OnEnter',function(self) GameTooltip:SetOwner(self,'ANCHOR_RIGHT'); GameTooltip:AddLine(T('Settings'),1,.82,0); GameTooltip:Show() end)
  gear:SetScript('OnLeave',GameTooltip_Hide)

  searchBox=CreateFrame('EditBox',nil,f,'InputBoxTemplate')
  searchBox:SetSize(220,20); searchBox:SetPoint('TOPRIGHT',-238,-37); searchBox:SetAutoFocus(false)
  local searchIcon=searchBox:CreateTexture(nil,'OVERLAY')
  searchIcon:SetTexture('Interface\\Common\\UI-Searchbox-Icon'); searchIcon:SetSize(14,14); searchIcon:SetPoint('RIGHT',-4,-1); searchIcon:SetVertexColor(.7,.7,.7)
  local placeholder=searchBox:CreateFontString(nil,'OVERLAY','GameFontDisableSmall')
  placeholder:SetPoint('LEFT',2,0); placeholder:SetPoint('RIGHT',-20,0); placeholder:SetJustifyH('LEFT')
  placeholder:SetText(T('Search recipes, crafters, reagents...'))
  local function syncPlaceholder(self) placeholder:SetShown(self:GetText()=='' and not self:HasFocus()) end
  searchBox:SetScript('OnTextChanged',function(self) syncPlaceholder(self); update() end)
  searchBox:SetScript('OnEscapePressed',function(self) self:ClearFocus() end)
  searchBox:SetScript('OnEnterPressed',function(self) self:ClearFocus() end)
  searchBox:SetScript('OnEditFocusGained',syncPlaceholder)
  searchBox:SetScript('OnEditFocusLost',function(self) self:HighlightText(0,0); syncPlaceholder(self) end)

  matsCheck=CreateFrame('CheckButton',nil,f,'UICheckButtonTemplate')
  matsCheck:SetSize(24,24); matsCheck:SetPoint('LEFT',searchBox,'RIGHT',8,0)
  matsCheck:SetChecked(GuildForgeDB.ui.matsOnly)
  local matsLabel=f:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall')
  matsLabel:SetPoint('LEFT',matsCheck,'RIGHT',0,1); matsLabel:SetText(T('Have mats'))
  matsCheck:SetScript('OnClick',function(self) releaseSearchFocus(); GuildForgeDB.ui.matsOnly=self:GetChecked() and true or false; update() end)
  matsCheck:SetScript('OnEnter',function(self)
    GameTooltip:SetOwner(self,'ANCHOR_RIGHT'); GameTooltip:AddLine(T('Only show recipes you have the reagents for in your bags'),1,1,1,true); GameTooltip:Show()
  end)
  matsCheck:SetScript('OnLeave',GameTooltip_Hide)
  onlineCheck=CreateFrame('CheckButton',nil,f,'UICheckButtonTemplate')
  onlineCheck:SetSize(24,24); onlineCheck:SetPoint('LEFT',matsLabel,'RIGHT',6,-1)
  onlineCheck:SetChecked(GuildForgeDB.ui.onlineOnly)
  local onlineLabel=f:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall')
  onlineLabel:SetPoint('LEFT',onlineCheck,'RIGHT',0,1); onlineLabel:SetText(T('Online only'))
  -- Room for the two filters right of the search box, however long their labels are in this language.
  local filters=8+24+(matsLabel:GetStringWidth() or 0)+6+24+(onlineLabel:GetStringWidth() or 0)+20
  searchBox:SetPoint('TOPRIGHT',-math.max(238,math.floor(filters)),-37)
  onlineCheck:SetScript('OnClick',function(self) releaseSearchFocus(); GuildForgeDB.ui.onlineOnly=self:GetChecked() and true or false; update() end)
  onlineCheck:SetScript('OnEnter',function(self)
    GameTooltip:SetOwner(self,'ANCHOR_RIGHT'); GameTooltip:AddLine(T('Only show crafters who are online, and recipes one of them (or you) can make right now'),1,1,1,true); GameTooltip:Show()
  end)
  onlineCheck:SetScript('OnLeave',GameTooltip_Hide)

  local header=CreateFrame('Frame',nil,f,BACKDROP_TEMPLATE)
  header:SetPoint('TOPLEFT',16,-64); header:SetPoint('TOPRIGHT',-16,-64); header:SetHeight(40)
  headerIcon=header:CreateTexture(nil,'ARTWORK'); headerIcon:SetSize(32,32); headerIcon:SetPoint('LEFT',6,0); headerIcon:SetTexCoord(.07,.93,.07,.93)
  headerTitle=header:CreateFontString(nil,'OVERLAY','GameFontNormalLarge'); headerTitle:SetPoint('TOPLEFT',headerIcon,'TOPRIGHT',10,-2)
  headerSub=header:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall'); headerSub:SetPoint('BOTTOMLEFT',headerIcon,'BOTTOMRIGHT',10,3)
  -- Recipe order: by skill level (the default) or A-Z. Shown wherever recipe lists are.
  sortButton=smallButton(header,'',96); sortButton:SetPoint('TOPRIGHT',-6,-2)
  sortButton:SetScript('OnClick',function() releaseSearchFocus(); GuildForgeDB.ui.sortAZ=not GuildForgeDB.ui.sortAZ or nil; update() end)
  sortButton:SetScript('OnEnter',function(self)
    GameTooltip:SetOwner(self,'ANCHOR_RIGHT'); GameTooltip:AddLine(T('Recipe order'),1,.82,0)
    GameTooltip:AddLine(GuildForgeDB.ui.sortAZ and T('A to Z. Click to sort by skill level instead.') or T('By skill level, lowest first. Click to sort A to Z instead.'),.85,.85,.85,true)
    GameTooltip:Show()
  end)
  sortButton:SetScript('OnLeave',GameTooltip_Hide)

  local inset=CreateFrame('Frame',nil,f,BACKDROP_TEMPLATE)
  inset:SetPoint('TOPLEFT',16,-108); inset:SetPoint('BOTTOMRIGHT',-16,34); skin(inset,.75,.55,.45,.28)
  scrollFrame=CreateFrame('ScrollFrame','GuildForgeScrollFrame',inset,'UIPanelScrollFrameTemplate')
  scrollFrame:SetPoint('TOPLEFT',8,-8); scrollFrame:SetPoint('BOTTOMRIGHT',-30,8)
  scrollFrame:SetScript('OnMouseDown',releaseSearchFocus)
  scrollContent=CreateFrame('Frame',nil,scrollFrame); scrollContent:SetSize(CONTENT_W,100)
  scrollContent:EnableMouse(true); scrollContent:SetScript('OnMouseDown',releaseSearchFocus)
  scrollFrame:SetScrollChild(scrollContent)

  f.settingsPanel=GF.makeSettingsPanel(f,inset)
  gear:SetScript('OnClick',function() releaseSearchFocus(); f.settingsPanel:SetShown(not f.settingsPanel:IsShown()) end)

  status=f:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall'); status:SetPoint('BOTTOMLEFT',22,16)

  makeTab(1,'Home')
  makeTab(2,'All')
  for i,prof in ipairs(professions) do makeTab(i+2,prof) end
  makeTab(#professions+3,'Shopping')
  makeTab(#professions+4,'Requests')

  f:SetScript('OnMouseDown',releaseSearchFocus)
  f:SetScript('OnHide',releaseSearchFocus)
  if WorldFrame and WorldFrame.HookScript then
    WorldFrame:HookScript('OnMouseDown',releaseSearchFocus)
  end
  f:Hide()
end
local function toggle()
  if not window then makeWindow() end
  if window:IsShown() then window:Hide() else save(); window:Show(); update() end
end
local function openSettings()
  if not window then makeWindow() end
  if not window:IsShown() then save(); window:Show(); update() end
  window.settingsPanel:Show()
end
-- Welcome: a short tour the first time GuildForge loads, and again from Settings or /gf welcome. It also says
-- what new players most often miss: only guildmates who have GuildForge too show up.
GF.WELCOME_STEPS={
  {'Interface\\Icons\\INV_Misc_Book_09',T('Share your professions'),T('Open each of your profession windows once. GuildForge shares your skills and recipes with the guild and keeps them current as you learn more.')},
  {'Interface\\Icons\\INV_Shirt_GuildTabard_01',T('Open GuildForge'),T('Click the GF button on your minimap or type /gf. Home shows who is online and guild news; the tabs down the side list every profession.')},
  {'Interface\\Icons\\INV_Misc_Spyglass_02',T('Find a crafter'),T('Search for any recipe, crafter or reagent. Click a recipe to see its reagents and who can make it, then ask them or add it to your shopping list.')},
  {'Interface\\Icons\\INV_Misc_Note_01',T('Post a request'),T('Nobody online who can make it? Post a request: guildmates who can make it see it on the Request Board and get a chat message.')},
}
function GF.openWelcome()
  if GuildForgeDB then GuildForgeDB.settings.welcomeSeen=true end
  local d=GF.welcome
  if not d then
    d=CreateFrame('Frame','GuildForgeWelcome',UIParent,BACKDROP_TEMPLATE)
    GF.welcome=d
    d:SetSize(480,440); d:SetPoint('CENTER',0,40); d:SetFrameStrata('DIALOG'); d:SetToplevel(true)
    d:SetMovable(true); d:EnableMouse(true); d:RegisterForDrag('LeftButton'); d:SetClampedToScreen(true)
    d:SetScript('OnDragStart',d.StartMoving); d:SetScript('OnDragStop',d.StopMovingOrSizing)
    if d.SetBackdrop then
      d:SetBackdrop({bgFile='Interface\\DialogFrame\\UI-DialogBox-Background',edgeFile='Interface\\DialogFrame\\UI-DialogBox-Border',tile=true,tileSize=32,edgeSize=32,insets={left=11,right=12,top=12,bottom=11}})
    end
    local backing=d:CreateTexture(nil,'BACKGROUND',nil,-8)
    backing:SetPoint('TOPLEFT',11,-12); backing:SetPoint('BOTTOMRIGHT',-12,11); backing:SetColorTexture(.07,.05,.035,1)
    tinsert(UISpecialFrames,'GuildForgeWelcome')
    local close=CreateFrame('Button',nil,d,'UIPanelCloseButton'); close:SetPoint('TOPRIGHT',-6,-6)
    local logo=d:CreateTexture(nil,'ARTWORK'); logo:SetSize(36,36); logo:SetPoint('TOPLEFT',26,-24)
    logo:SetTexture(professionIcons.Blacksmithing); logo:SetTexCoord(.07,.93,.07,.93)
    local title=d:CreateFontString(nil,'OVERLAY','GameFontNormalLarge'); title:SetPoint('TOPLEFT',logo,'TOPRIGHT',12,-2)
    title:SetText(T('Welcome to GuildForge'))
    local intro=d:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall'); intro:SetPoint('TOPLEFT',title,'BOTTOMLEFT',0,-4)
    intro:SetWidth(370); intro:SetJustifyH('LEFT')
    intro:SetText(T('See who in your guild can craft what, and what it takes to make it.'))
    -- Each step: an icon, a heading and two or three lines of text, which is taller than the icon, so the next
    -- step hangs off the bottom of this one's text.
    local above
    local textHeight=0
    for _,step in ipairs(GF.WELCOME_STEPS) do
      local icon=d:CreateTexture(nil,'ARTWORK'); icon:SetSize(28,28); icon:SetTexture(step[1]); icon:SetTexCoord(.07,.93,.07,.93)
      if above then icon:SetPoint('TOPLEFT',above,'BOTTOMLEFT',-40,-12) else icon:SetPoint('TOPLEFT',logo,'BOTTOMLEFT',4,-20) end
      local head=d:CreateFontString(nil,'OVERLAY','GameFontNormal'); head:SetPoint('TOPLEFT',icon,'TOPRIGHT',12,0)
      head:SetJustifyH('LEFT'); head:SetText(step[2])
      local body=d:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall'); body:SetPoint('TOPLEFT',head,'BOTTOMLEFT',0,-3)
      body:SetWidth(360); body:SetJustifyH('LEFT'); body:SetJustifyV('TOP'); body:SetText(step[3])
      textHeight=textHeight+math.max(28,(head:GetStringHeight() or 14)+3+(body:GetStringHeight() or 24))+12
      above=body
    end
    -- The one thing to know: guildmates without GuildForge don't show up.
    local note=CreateFrame('Frame',nil,d)
    note:SetPoint('TOPLEFT',above,'BOTTOMLEFT',-44,-16); note:SetPoint('RIGHT',d,'RIGHT',-26,0)
    local tint=note:CreateTexture(nil,'BACKGROUND'); tint:SetAllPoints(); tint:SetColorTexture(.9,.65,.2,.14)
    local bar=note:CreateTexture(nil,'ARTWORK'); bar:SetPoint('TOPLEFT'); bar:SetPoint('BOTTOMLEFT'); bar:SetWidth(3); bar:SetColorTexture(1,.75,.25,.9)
    local noteText=note:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall'); noteText:SetPoint('TOPLEFT',12,-8)
    noteText:SetWidth(400); noteText:SetJustifyH('LEFT'); noteText:SetJustifyV('TOP')
    noteText:SetText('|cffffd100'..T('Works with guildmates who have GuildForge.')..'|r '..T("Only guildmates with GuildForge 1.4.0 or newer show up and see your professions. Anyone without it isn't listed, so ask your guild to install it."))
    note:SetHeight((noteText:GetStringHeight() or 30)+16)
    -- Longer languages wrap to more lines: grow the window to fit (logo and title 80, note and buttons below).
    d:SetHeight(math.max(440,80+textHeight+4+note:GetHeight()+70))
    local hint=d:CreateFontString(nil,'OVERLAY','GameFontDisableSmall'); hint:SetPoint('BOTTOMLEFT',26,24)
    hint:SetText(T('Show this again from Settings.'))
    local done=smallButton(d,T('Got it'),90); done:SetPoint('BOTTOMRIGHT',-24,18); GF.fitButton(done,90)
    done:SetScript('OnClick',function() d:Hide() end)
    local open=smallButton(d,T('Open GuildForge'),130); open:SetPoint('RIGHT',done,'LEFT',-8,0); GF.fitButton(open,130)
    open:SetScript('OnClick',function()
      d:Hide()
      if not (window and window:IsShown()) then toggle() end
    end)
  end
  d:Show()
end
-- Esc > Options > AddOns entry on clients with the modern Settings panel (WoW: Forever).
function GF.registerOptions()
  if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return end
  local panel=CreateFrame('Frame')
  local title=panel:CreateFontString(nil,'OVERLAY','GameFontNormalLarge'); title:SetPoint('TOPLEFT',16,-16); title:SetText('GuildForge')
  local text=panel:CreateFontString(nil,'OVERLAY','GameFontHighlight'); text:SetPoint('TOPLEFT',title,'BOTTOMLEFT',0,-8)
  text:SetText(T('Settings live in the GuildForge window. You can also use the GF minimap button or /guildforge.'))
  local open=CreateFrame('Button',nil,panel,'UIPanelButtonTemplate')
  open:SetSize(200,24); open:SetPoint('TOPLEFT',text,'BOTTOMLEFT',0,-12); open:SetText(T('Open GuildForge settings')); GF.fitButton(open,200)
  open:SetScript('OnClick',function()
    if SettingsPanel and HideUIPanel then HideUIPanel(SettingsPanel) end
    openSettings()
  end)
  Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(panel,'GuildForge'))
end

-- Minimap button: a "GF" bubble with a badge counting guildmates online with GuildForge.
-- It sits on the same ring as LibDBIcon buttons (most addons' minimap buttons) and follows
-- square minimaps. Which quarters of the minimap are round, per shape (LibDBIcon's table):
GF.minimapShapes={
  ROUND={true,true,true,true}, SQUARE={false,false,false,false},
  ['CORNER-TOPLEFT']={false,false,false,true}, ['CORNER-TOPRIGHT']={false,false,true,false},
  ['CORNER-BOTTOMLEFT']={false,true,false,false}, ['CORNER-BOTTOMRIGHT']={true,false,false,false},
  ['SIDE-LEFT']={false,true,false,true}, ['SIDE-RIGHT']={true,false,true,false},
  ['SIDE-TOP']={false,false,true,true}, ['SIDE-BOTTOM']={true,true,false,false},
  ['TRICORNER-TOPLEFT']={false,true,true,true}, ['TRICORNER-TOPRIGHT']={true,false,true,true},
  ['TRICORNER-BOTTOMLEFT']={true,true,false,true}, ['TRICORNER-BOTTOMRIGHT']={true,true,true,false},
}
function GF.minimapOffset(degrees)
  local angle=math.rad(degrees or 200)
  local x,y=math.cos(angle),math.sin(angle)
  local q=1
  if x<0 then q=q+1 end
  if y>0 then q=q+2 end
  local shape=GetMinimapShape and GetMinimapShape() or 'ROUND'
  local round=(GF.minimapShapes[shape] or GF.minimapShapes.ROUND)[q]
  local w,h=Minimap:GetWidth()/2+5,Minimap:GetHeight()/2+5
  if round then return x*w,y*h end
  local dw,dh=math.sqrt(2*w*w)-10,math.sqrt(2*h*h)-10
  return math.max(-w,math.min(x*dw,w)),math.max(-h,math.min(y*dh,h))
end
local function positionMinimap()
  minimapButton:ClearAllPoints()
  minimapButton:SetPoint('CENTER',Minimap,'CENTER',GF.minimapOffset(GuildForgeDB.minimap.angle))
end
local function showMinimapTooltip(self)
  GameTooltip:SetOwner(self,'ANCHOR_LEFT')
  GameTooltip:AddLine('GuildForge',1,.82,0)
  local users=activeUsers(true)
  GameTooltip:AddLine(T('{1} online with GuildForge',#users),1,1,1)
  for i=1,math.min(#users,15) do GameTooltip:AddLine('   '..users[i],.55,.9,.55) end
  if #users>15 then GameTooltip:AddLine('   '..T('and {1} more',#users-15),.6,.6,.6) end
  local _,ready=GF.gatherCooldowns(nil,'')
  if ready>0 then GameTooltip:AddLine(ready==1 and T('1 profession cooldown ready') or T('{1} profession cooldowns ready',ready),.4,1,.4) end
  local canMake=GF.requestsYouCanMake()
  if canMake>0 then GameTooltip:AddLine(canMake==1 and T('1 request you can make') or T('{1} requests you can make',canMake),.4,1,.4) end
  GameTooltip:AddLine(' ')
  GameTooltip:AddLine('|cffffd100'..T('Left-click')..'|r  '..T('open GuildForge'),.85,.85,.85)
  GameTooltip:AddLine('|cffffd100'..T('Right-click')..'|r  '..T('sync with guild'),.85,.85,.85)
  GameTooltip:AddLine('|cffffd100'..T('Drag')..'|r  '..T('move this button'),.85,.85,.85)
  GameTooltip:Show()
end
refreshMinimap=function()
  if not minimapButton then return end
  minimapButton.count:SetText(#activeUsers())
  if GameTooltip:IsOwned(minimapButton) then showMinimapTooltip(minimapButton) end
end
function GF.makeMinimapButton()
  local b=CreateFrame('Button','GuildForgeMinimapButton',Minimap)
  minimapButton=b
  b:SetSize(31,31); b:SetFrameStrata('MEDIUM'); b:SetFrameLevel(8)
  b:RegisterForClicks('LeftButtonUp','RightButtonUp'); b:RegisterForDrag('LeftButton')
  b:SetHighlightTexture('Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight')
  local bg=b:CreateTexture(nil,'BACKGROUND')
  bg:SetTexture('Interface\\Minimap\\UI-Minimap-Background'); bg:SetSize(24,24); bg:SetPoint('CENTER')
  bg:SetVertexColor(.35,.2,.08)
  local border=b:CreateTexture(nil,'OVERLAY')
  border:SetTexture('Interface\\Minimap\\MiniMap-TrackingBorder'); border:SetSize(50,50); border:SetPoint('TOPLEFT')
  local text=b:CreateFontString(nil,'ARTWORK')
  text:SetFont('Fonts\\FRIZQT__.TTF',10,'OUTLINE'); text:SetPoint('CENTER',bg,'CENTER',0,0)
  text:SetTextColor(1,.82,0); text:SetText('GF')
  local badge=CreateFrame('Frame',nil,b)
  badge:SetSize(15,15); badge:SetPoint('CENTER',b,'TOPLEFT',28,-26); badge:SetFrameLevel(b:GetFrameLevel()+2)
  local badgeBg=badge:CreateTexture(nil,'ARTWORK')
  -- Green like the online dots in the list, so the count doesn't read as unread notifications.
  badgeBg:SetTexture(DOT_TEXTURE); badgeBg:SetAllPoints(); badgeBg:SetVertexColor(.1,.5,.1)
  b.count=badge:CreateFontString(nil,'OVERLAY')
  b.count:SetFont('Fonts\\FRIZQT__.TTF',8,'OUTLINE'); b.count:SetPoint('CENTER',0,0); b.count:SetTextColor(1,1,1)
  b:SetScript('OnClick',function(_,mouse) if mouse=='RightButton' then doSync() else toggle() end end)
  b:SetScript('OnEnter',showMinimapTooltip)
  b:SetScript('OnLeave',GameTooltip_Hide)
  b:SetScript('OnDragStart',function(self)
    self:SetScript('OnUpdate',function()
      local mx,my=Minimap:GetCenter()
      local px,py=GetCursorPosition()
      local scale=Minimap:GetEffectiveScale()
      GuildForgeDB.minimap.angle=math.deg(math.atan2(py/scale-my,px/scale-mx))
      positionMinimap()
    end)
  end)
  b:SetScript('OnDragStop',function(self) self:SetScript('OnUpdate',nil) end)
  positionMinimap()
  b:SetShown(not GuildForgeDB.minimap.hide)
  refreshMinimap()
end

-- Forever/modern clients list addons in the minimap's addon compartment; the TOC points here.
function GuildForge_OnAddonCompartmentClick(_,mouse)
  if mouse=='RightButton' then doSync() else toggle() end
end
-- /guildcraft stays as an alias for people used to the old name.
SLASH_GUILDFORGE1='/guildforge'; SLASH_GUILDFORGE2='/gforge'; SLASH_GUILDFORGE3='/guildprof'; SLASH_GUILDFORGE4='/guildcraft'; SLASH_GUILDFORGE5='/gf'
SlashCmdList['GUILDFORGE']=function(message)
  local slot,label=(message or ''):match('^%s*[Ll][Ii][Ss][Tt]%s+([123])%s*(.-)%s*$')
  if slot then
    slot=tonumber(slot)
    label=label:gsub('[|%c]','')
    if label=='-' then GuildForgeDB.listNames[slot]=nil
    elseif label~='' then
      -- Limit to 24 complete characters without splitting multibyte names.
      local n=0
      GuildForgeDB.listNames[slot]=label:gsub('[%z\1-\127\194-\244][\128-\191]*',function(c)
        n=n+1
        return n<=24 and c or ''
      end)
    end
    requestUpdate()
    GuildForgeAPI.OpenList(slot)
    return
  end
  message=(message or ''):lower():match('^%s*(.-)%s*$')
  if message=='status' then
    local count=0; for _ in pairs(db or {}) do count=count+1 end
    log(string.format('v%s; guild=%s; saved members=%d; messages sent=%d; completed syncs=%d; online with addon=%d',VERSION,tostring(IsInGuild and IsInGuild()),count,sent,received,#activeUsers()),true)
    log(string.format('recipe batches received=%d; recipe messages sent=%d; queued=%d; dropped after retries=%d; sending held=%s',recipeReceived,recipeSent,GF.queuedCount(),droppedMessages,tostring(GF.held==true)),true)
    log(string.format('sharing as %s (%s)',key(),GF.forever and 'WoW Forever' or 'Classic'),true)
  elseif message=='debug' then GF.debugReport()
  elseif message=='log' then GF.openLog()
  elseif message=='welcome' then GF.openWelcome()
  elseif message=='requests' or message=='home' or message=='shopping' then
    if not window then makeWindow() end
    if not window:IsShown() then save(); window:Show() end
    if message~='home' then searchBox:SetText('') end
    window:Raise()
    selectTab(message=='home' and 'Home' or message=='shopping' and 'Shopping' or 'Requests')
  elseif message=='scan' then GF.scanReport()
  elseif message=='clear' then StaticPopup_Show('GUILDFORGE_CLEAR')
  elseif message=='who' then
    local users=activeUsers(true)
    log(T('{1} online with GuildForge',#users)..':',true)
    for _,line in ipairs(users) do log('   '..line,true) end
  elseif message=='sync' then doSync()
  elseif message=='push' then GF.doPush()
  elseif message=='refresh' then GF.doRefresh()
  elseif message=='config' or message=='settings' or message=='options' then openSettings()
  elseif message=='minimap' then
    GuildForgeDB.minimap.hide=not GuildForgeDB.minimap.hide
    if minimapButton then minimapButton:SetShown(not GuildForgeDB.minimap.hide) end
    log(GuildForgeDB.minimap.hide and T('Minimap button hidden.') or T('Minimap button shown.'),true)
  elseif message=='help' then
    log(T('/guildforge opens the window; sync asks the guild for changes; push re-shares all your recipes; settings opens options; home and requests open those tabs; clear forgets received data and re-downloads it; minimap toggles the button; who lists guildmates and their versions; status shows counters; debug shows how names and messages are read; log opens the live message log; welcome shows the welcome tour again.'),true)
  else toggle() end
end
-- Each client lacks some of these events, and registering an unknown one throws.
for _,event in ipairs({'PLAYER_LOGIN','PLAYER_LOGOUT','SKILL_LINES_CHANGED','CHAT_MSG_ADDON','PLAYER_GUILD_UPDATE',
  'TRADE_SKILL_SHOW','TRADE_SKILL_UPDATE','TRADE_SKILL_LIST_UPDATE','TRADE_SKILL_DATA_SOURCE_CHANGED','CRAFT_SHOW','CRAFT_UPDATE',
  'TRAINER_SHOW','TRAINER_UPDATE','UNIT_SPELLCAST_SUCCEEDED',
  'GUILD_ROSTER_UPDATE','BAG_UPDATE','GET_ITEM_INFO_RECEIVED','ITEM_DATA_LOAD_RESULT'}) do
  pcall(frame.RegisterEvent,frame,event)
end
local syncReady=false
local summaryScheduled=false
local function later(seconds,fn)
  if C_Timer and C_Timer.After then C_Timer.After(seconds,fn) else fn() end
end

-- Clear my data: forget everything received from guildmates in this guild (and shared recipe details),
-- keep your own scans, then sync so the guild's current data downloads fresh.
clearMyData=function()
  if db and db~=tempMembers then
    local me=key()
    local mine=db[me]
    wipe(db)
    if mine then db[me]=mine end
  end
  wipe(tempMembers); wipe(recipePending); wipe(pullRequestedAt); wipe(selectedCrafter); wipe(cdStampSeen)
  wipe(GF.needs); wipe(GF.askedAt); wipe(GF.answers)
  local board=GF.requestBoard()
  for who in pairs(board or {}) do if who~=key() then board[who]=nil end end
  for _,list in pairs(recipeInfo or {}) do
    for tok,info in pairs(list) do
      if type(info)~='table' or info.remote then list[tok]=nil end
    end
  end
  requestUpdate()
  log(T('Cleared your GuildForge data. Downloading fresh data from the guild...'),true)
  doSync()
end
-- Recipe names in your language for the Discord bot (companion/guildforge_discord.py), written when you log out
-- or /reload. GuildForge itself never reads them back: everything it saves and shares is by ID.
function GF.saveNames()
  if type(GuildForgeDB)~='table' then return end
  local old=type(GuildForgeNames)=='table' and type(GuildForgeNames.recipes)=='table' and GuildForgeNames.recipes or {}
  local names={}
  local function add(tok)
    if type(tok)=='string' and names[tok]==nil then names[tok]=GF.lookupName(tok) or old[tok] or false end
  end
  for _,guild in pairs(GuildForgeDB.guilds or {}) do
    for _,record in pairs(guild.members or {}) do
      if type(record)=='table' then
        for _,list in pairs(record.recipes or {}) do
          for _,tok in ipairs(type(list)=='table' and list or {}) do add(tok) end
        end
        for k in pairs(record.cooldowns or {}) do if k~='t' then add(k) end end
      end
    end
    for _,e in ipairs(guild.news or {}) do add(e.r) end
    for _,posted in pairs(guild.requests or {}) do
      for _,r in pairs(type(posted)=='table' and posted or {}) do if type(r)=='table' then add(r.tok) end end
    end
  end
  for tok,name in pairs(names) do if not name then names[tok]=nil end end
  GuildForgeNames={locale=GetLocale and GetLocale() or nil,updated=now(),recipes=names,transmute=GF.transmuteWord()}
end
-- Post a request: how many (1 to 99) and an optional note, both sent to everyone with the request.
function GF.requestQty(text) return math.max(1,math.min(99,math.floor(tonumber(text) or 1))) end
function GF.requestDialog()
  if GF.reqDialog then return GF.reqDialog end
  local d=CreateFrame('Frame','GuildForgeRequestDialog',UIParent,BACKDROP_TEMPLATE)
  GF.reqDialog=d
  d:SetSize(340,156); d:SetPoint('CENTER',0,80); d:SetFrameStrata('FULLSCREEN_DIALOG'); d:SetToplevel(true); d:EnableMouse(true)
  if d.SetBackdrop then
    d:SetBackdrop({bgFile='Interface\\DialogFrame\\UI-DialogBox-Background',edgeFile='Interface\\DialogFrame\\UI-DialogBox-Border',tile=true,tileSize=32,edgeSize=32,insets={left=11,right=12,top=12,bottom=11}})
  end
  tinsert(UISpecialFrames,'GuildForgeRequestDialog')
  d.title=fontString(d,'GameFontNormal','CENTER'); d.title:SetPoint('TOP',0,-20); d.title:SetWidth(300)
  local hint=fontString(d,'GameFontDisableSmall','CENTER'); hint:SetPoint('TOP',d.title,'BOTTOM',0,-4)
  hint:SetText(T('Guildmates who can make it will see it.'))
  local amountLabel=fontString(d,'GameFontHighlightSmall'); amountLabel:SetPoint('TOPLEFT',26,-66); amountLabel:SetText(T('Amount'))
  d.minus=smallButton(d,'-',24); d.minus:SetPoint('LEFT',d,'TOPLEFT',120,-71)
  d.qty=CreateFrame('EditBox',nil,d,'InputBoxTemplate')
  d.qty:SetSize(30,20); d.qty:SetPoint('LEFT',d.minus,'RIGHT',10,0); d.qty:SetAutoFocus(false)
  d.qty:SetNumeric(true); d.qty:SetMaxLetters(2); d.qty:SetJustifyH('CENTER')
  d.plus=smallButton(d,'+',24); d.plus:SetPoint('LEFT',d.qty,'RIGHT',4,0)
  local noteLabel=fontString(d,'GameFontHighlightSmall'); noteLabel:SetPoint('TOPLEFT',26,-94); noteLabel:SetText(T('Note (optional)'))
  d.note=CreateFrame('EditBox',nil,d,'InputBoxTemplate')
  d.note:SetSize(190,20); d.note:SetPoint('LEFT',d,'TOPLEFT',126,-99); d.note:SetAutoFocus(false); d.note:SetMaxLetters(60)
  d.post=smallButton(d,T('Post'),90); d.post:SetPoint('BOTTOMRIGHT',d,'BOTTOM',-4,18)
  d.cancel=smallButton(d,CANCEL or 'Cancel',90); d.cancel:SetPoint('BOTTOMLEFT',d,'BOTTOM',4,18)
  local function step(n) d.qty:SetText(tostring(GF.requestQty(GF.requestQty(d.qty:GetText())+n))) end
  local function post()
    local data=d.data
    d:Hide()
    if data and GF.postRequest(data.prof,data.tok,GF.requestQty(d.qty:GetText()),d.note:GetText()) then selectTab('Requests') end
  end
  d.minus:SetScript('OnClick',function() step(-1) end)
  d.plus:SetScript('OnClick',function() step(1) end)
  d.post:SetScript('OnClick',post)
  d.cancel:SetScript('OnClick',function() d:Hide() end)
  for _,box in ipairs({d.qty,d.note}) do
    box:SetScript('OnEnterPressed',post)
    box:SetScript('OnEscapePressed',function() d:Hide() end)
    box:SetScript('OnTabPressed',function(self) (self==d.qty and d.note or d.qty):SetFocus() end)
  end
  d:SetScript('OnHide',function() d.qty:ClearFocus(); d.note:ClearFocus() end)
  d:Hide()
  return d
end
function GF.askRequest(prof,tok,qty)
  local d=GF.requestDialog()
  d.data={prof=prof,tok=tok}
  d.title:SetText(T('Request {1}',GF.recipeName(prof,tok)))
  d.qty:SetText(tostring(GF.requestQty(qty))); d.note:SetText('')
  d:Show()
  d.qty:SetFocus(); d.qty:HighlightText()
end
StaticPopupDialogs['GUILDFORGE_CLEAR']={
  text=T('Clear your GuildForge data?')..'\n\n'..T('Everything received from guildmates is removed and downloaded again. Your own professions and recipes are kept.'),
  button1=YES, button2=NO,
  OnAccept=function() clearMyData() end,
  timeout=0, whileDead=true, hideOnEscape=true,
}
frame:SetScript('OnEvent',function(_,event,...)
  if event=='PLAYER_LOGIN' then
    GF.initDB(); selectGuild(); save()
    local register=(C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) or RegisterAddonMessagePrefix
    if register then GF.prefixResults={register(PREFIX),register(RECIPE_PREFIX),register(LEGACY_PREFIX)} end
    GF.makeMinimapButton()
    GF.registerOptions()
    GF.hookTooltips()
    requestRoster()
    log(T('v{1} loaded. Click the GF minimap button or type /guildforge to open.',VERSION))
    if GF.wasReset then
      log(T('GuildForge now shares recipes by ID and started fresh. Open each of your profession windows once to share your recipes again. Guildmates need 1.4.0 or later to sync with you.'),true)
    end
    -- The welcome tour, once, after the login messages have settled.
    if not GuildForgeDB.settings.welcomeSeen then later(3,function() if not GuildForgeDB.settings.welcomeSeen then GF.openWelcome() end end) end
    -- Probe first so our name matches what guildmates see before the real sync goes out.
    later(2,function() addonSend('V|'..key()..'|'..VERSION); GF.legacyHello() end)
    later(6,GF.fillTrainerItems)
    later(5,function()
      syncReady=true
      checkCooldowns()
      if GuildForgeDB.settings.syncOnLogin then rollCall(true) else sendSummary() end
    end)
  elseif event=='PLAYER_LOGOUT' then
    GF.saveNames()
  elseif event=='TRADE_SKILL_SHOW' or event=='TRADE_SKILL_UPDATE' or event=='TRADE_SKILL_LIST_UPDATE' or event=='TRADE_SKILL_DATA_SOURCE_CHANGED' or event=='CRAFT_SHOW' or event=='CRAFT_UPDATE' then
    if not scanScheduled then scanScheduled=true; later(0.3,scanRecipes) end
    -- Forever's profession window opens before its recipes load; look again once they have.
    if event=='TRADE_SKILL_SHOW' then later(2,scanRecipes); later(5,scanRecipes) end
  elseif event=='TRAINER_SHOW' or event=='TRAINER_UPDATE' then
    later(0.3,GF.scanTrainer)
  elseif event=='UNIT_SPELLCAST_SUCCEEDED' then
    local unit,_,spellID=...
    if unit=='player' and not isSecret(spellID) and COOLDOWN_SPELLS[spellID] then
      later(1,function() if checkCooldowns() then queueCooldowns(); requestUpdate() end end)
    end
  elseif event=='SKILL_LINES_CHANGED' then
    save(); requestUpdate(); announce(false)
  elseif event=='PLAYER_GUILD_UPDATE' then
    -- Joining a guild mid-session needs a fresh roll call; at login the 5-second sync handles it.
    if selectGuild() then save(); if syncReady then rollCall(true) end end
    requestRoster(); requestUpdate()
  elseif event=='GUILD_ROSTER_UPDATE' then
    GF.refreshRoster()
    if selectGuild() then save() end
    GF.pruneFormerMembers(); refreshMinimap(); requestUpdate()
  elseif event=='BAG_UPDATE' then
    requestRedraw()
  elseif event=='GET_ITEM_INFO_RECEIVED' or event=='ITEM_DATA_LOAD_RESULT' then
    -- An item name arrived: recipes named by their item can show it now.
    if GF.namesPending then GF.namesPending=false; GF.dataVersion=GF.dataVersion+1 end
    requestRedraw()
  elseif event=='CHAT_MSG_ADDON' then
    local prefix,msg,channel,sender=...
    -- Counts for /gf debug: every addon's messages, and ours that arrive somewhere unexpected.
    GF.addonEvents=(GF.addonEvents or 0)+1
    if prefix==LEGACY_PREFIX then
      -- 1.3.x and older: only their version notices are read; their data can't mix with 1.4.0's.
      if channel=='GUILD' and type(msg)=='string' and not isSecret(msg) and msg:sub(1,2)=='V|' then GF.heardLegacy(msg,sender) end
      return
    end
    if prefix==PREFIX or prefix==RECIPE_PREFIX then
      GF.ourEvents=(GF.ourEvents or 0)+1
      if channel~='GUILD' or type(msg)~='string' or isSecret(msg) then
        GF.note('got on '..GF.plainText(channel)..' from '..GF.plainText(sender)..(isSecret(msg) and ' (message hidden by the game)' or ''))
      end
    end
    if channel=='GUILD' and prefix==PREFIX and type(msg)=='string' and not isSecret(msg) and msg:sub(1,2)=='V|' then
      local who,version,flag=msg:match('^V|([^|]+)|?([^|]*)|?(.*)$')
      if who==key() and not isSecret(sender) then GF.learnOwnName(sender); requestUpdate(); return end
      if who and senderMatches(sender,who) then
        GF.noteVersion(who,version)
        -- Reply to a roll call after a random delay so a big guild's answers trickle in.
        if flag=='r' and syncReady and not summaryScheduled then
          summaryScheduled=true
          later(1+math.random()*9,function() summaryScheduled=false; sendSummary() end)
        end
      end
    end
    if channel=='GUILD' and (prefix==PREFIX or prefix==RECIPE_PREFIX) and type(msg)=='string' then
      if not isSecret(msg) then
        local named=msg:match('^[^|]+|([^|]+)')
        GF.note('got from '..GF.plainText(sender)..': '..msg..(senderMatches(sender,named) and '' or '  REJECTED: sender is not '..tostring(named)))
      end
      -- Count by the name in the payload when the client hides the sender.
      local who=isSecret(sender) and msg:match('^[^|]+|([^|]+)') or sender
      if senderMatches(sender,who) and nameId(who)~=nameId(key()) then GF.markSeen(who) end
    end
    if channel=='GUILD' then
      -- Handlers mark data changes themselves; a redraw keeps who's online and "updated" times current.
      if prefix==PREFIX then GF.parseMessage(msg,sender); requestRedraw() end
      if prefix==RECIPE_PREFIX then GF.receiveRecipe(msg,sender) end
    end
  end
end)
frame:SetScript('OnUpdate',function(_,elapsed)
  -- Professions channel first: it carries the small, time-sensitive messages.
  if GF.watchBlocked(elapsed) and syncReady then rollCall(true) end
  if not GF.held and (next(GF.needs) or next(GF.answers)) then GF.flushNeeds() end
  local canSend=GF.queuedCount()>0 and IsInGuild and IsInGuild() and not GF.held
  for _,channel in ipairs(GF.channels) do GF.drainChannel(channel,elapsed,canSend) end
  if GF.announceDue and now()>=GF.announceDue then announce(false) end
  -- Coalesce bursts of sync messages and bag events into one redraw.
  sinceUpdate=sinceUpdate+elapsed
  if updatePending and sinceUpdate>=0.2 then update() end
  sinceRoster=sinceRoster+elapsed
  if sinceRoster>=60 then
    sinceRoster=0; requestRoster()
    if checkCooldowns() then queueCooldowns() end
    -- Keeps cooldown countdowns and "seen" times current while the window is open.
    requestRedraw()
  end
end)
print('|cff00ff00GuildForge: v'..VERSION..' Lua loaded; slash commands registered.|r')
