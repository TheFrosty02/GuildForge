-- GuildForge's own words in the player's language. GuildForge.lua is written in English and looks each phrase
-- up here (GF.T); a phrase with no translation shows in English. {1}, {2}... stand for the numbers and names
-- filled in, so a translation can put them wherever its grammar needs them.
-- Recipe, item, reagent and profession names aren't here: the game supplies those in the player's language.
local _,GF=...
GF.L=GF.L or {}
GF.locale=GetLocale and GetLocale() or 'enUS'
-- Each language file starts with this and stops when the player uses another language.
function GF.useLocale(codes)
  for code in codes:gmatch('%S+') do
    if code==GF.locale then return true end
  end
  return false
end
function GF.addStrings(strings)
  for english,text in pairs(strings) do GF.L[english]=text end
end
