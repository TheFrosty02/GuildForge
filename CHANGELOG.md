# Changelog

All notable changes to GuildForge are listed here.

## [1.5.0] - 2026-12-27

### Reusable crafting kits

Open `/gf shopping`. The three list cards show how many crafts each list could make from the same bags. Each card is an independent estimate. The selected list has a material bar with green for packed stock, blue for personal withdrawals, purple for incoming requests and orange for the remaining shortage.

Choose **Save kit** to store the current quantities and recipe priority in that slot. The ×1, ×2, ×5 and ×10 buttons replace the active list from this saved base. For example, switching from ×5 to ×2 leaves two batches. **Replace kit** saves a new base. **Undo** reverses the most recent kit operation in that slot during the current session, before manual edits.

**Review in GuildHold** opens the selected list in Crafting mode. Switch to Combined to add Village Command hunts and personal supplies. Saving or scaling a kit doesn't request anything.

### Craft priorities and named lists

Use `/gf list 2 Raid Night` to name and open a list. Use `/gf list 2` to switch to it or `/gf list 2 -` to restore its default name. Hover over any slot to see its name and recipe count.

Click a recipe on the shopping list to give it first use of your bag materials. Click it again to clear that preference. The other recipes draw from what remains in alphabetical order. Searching leaves this allocation unchanged. Hold Shift while pressing **+** or **−** to change the quantity by five.

The ready count includes only complete crafts with known materials. Bank withdrawals and pending deliveries appear separately. Village Command can preview a list linked to an event without switching the active list.

### Shopping lists and supply planning

Type `/gf shopping` to switch between three saved lists. Your current list starts in slot 1. Adding a recipe and inspecting item tooltips use the selected list. **Undo clear** recovers the last cleared contents of an empty slot.

The supply plan separates packed materials, personal bank withdrawals, pending deliveries and the remaining shortage. **Include my bank** counts stock reported by the game. Only items in your bags count as packed. Incomplete recipes are flagged.

With GuildHold 1.1, preview each source and what to gather elsewhere. The shopping list deducts open and approved requests addressed to you, even if they were placed for another purpose. Mailed items stop counting until collected. Review the plan before requesting. Guild rules and available stock can still limit fulfillment.

## [1.4.3] - 2026-12-04

### Fixed
- **Not known in guild keeps recipes that make the same item apart.** On Forever, recipes seen at trainers are saved by the spell they teach, so Goblin Mortar and The Mortar: Reloaded both show, and each is named like the recipe, not like the item it makes. Classic Era trainers don't name the spell, so there they're still matched by the item or enchant they make.
- **Trainer recipes from a guildmate show their item.** On Forever, a trainer recipe that arrives by its spell now gets the item it makes from your own game: the item's icon, quality color and tooltip in Not known in guild. Nothing extra is sent; if the game can't answer yet, GuildForge asks again when you open a profession window and after login.

## [1.4.2] - 2026-12-04

### Changed
- **Bind-on-pickup items can't be requested.** A crafted item that binds when it's made can't be traded, so a guildmate can't make it for you. Each profession now lists these in their own section at the bottom, **Bind on pickup (crafter only)**, closed by default. Expanded, they still show reagents and crafters, but no Ask, Request or guild bank craft order. The request board won't post one, and nobody can take an older one; its poster can cancel it. Enchants aren't affected.

## [1.4.1] - 2026-12-01

### Fixed
- **A transmute on cooldown no longer shows Ready.** All transmutes share one timer in GuildForge. A transmute that read as ready could overwrite Arcanite's 48 hours, so the timer flipped between ready and busy. The longest reading now counts, and a ready reading can't cut a running cooldown short.
- **Mooncloth and other long cooldowns no longer show about 50 days too long.** A cooldown started before your computer last restarted reads about 49.7 days off in the game; GuildForge now corrects for it.

## [1.4.0] - 2026-12-01

**Everyone in the guild needs this version to share with each other.** It talks on new guild channels, and the first time it loads it clears GuildForge's saved data once; your window, minimap and tooltip settings stay. Open each of your profession windows once afterwards to share your recipes again.

### Changed
- **Everything is saved and shared by ID**, the same in every game language: recipes, reagents, requests, guild news, cooldowns and the shopping list. Names come from your game when they're shown, so guildmates playing in Spanish and in English each read the other's recipes in their own language, with nothing to translate.
- **Far fewer messages.** A recipe's reagents go out once for the whole guild, to whoever doesn't have them yet, instead of with every crafter's list. Professions ride in each guildmate's one check-in message, a request is one message instead of two, cooldowns go out together, and numbers are packed. Measured: three tailors sharing overlapping lists took 25 messages instead of 60, and a guildmate logging in afterwards 21 instead of 54.
- **A faster window in big guilds.** Each profession's crafters and recipes are kept until guild data changes, instead of being rebuilt on every bag update and redraw.
- **Older versions are told to update.** Guildmates on 1.3.x or older can't read this version's messages: they're told it's out when they log in or sync, and they show in your minimap tooltip with their version.

### Added
- **GuildForge speaks your language:** German, French, Spanish (Spain and Latin America), Brazilian Portuguese, Russian, Korean, and Simplified and Traditional Chinese, picked from your game's language. Buttons, tooltips, the welcome tour, settings and chat messages are translated; slash commands stay the same (`/gf sync` and so on), and the message log stays in English for bug reports. Native speakers are welcome to suggest better wording.
- **Welcome tour** the first time GuildForge loads: how to share your professions, open the window, find a crafter and post a request, and that only guildmates who have GuildForge show up. **Show welcome** in Settings (or `/gf welcome`) shows it again.
- **Online only**, next to Have mats: only crafters who are online, and recipes one of them (or you) can make right now.
- **Sort: skill / A-Z**, above recipe lists: by skill level as before, or alphabetically.

### Note
- **Not known in guild** matches trainer recipes by the item or enchant they make. A trainer recipe the game names neither for isn't listed.
- **Discord bot:** update `guildforge_discord.py` along with the addon. It reads recipe names from GuildForgeNames, a second table GuildForge saves in the same file when you log out, in your game's language; GuildForgeDB itself now holds IDs only.

## [1.3.4] - 2026-11-29

### Fixed
- **Guild sync works again alongside the other guild addons.** The shared send budget in 1.3.3 could hold up short replies a guildmate was waiting for, so roll calls went out late and some guildmates didn't show as online with GuildForge.
- **Quick replies go first.** Short messages a guildmate is waiting for (GuildHold's offers and answers, GuildForge's roll calls and replies) skip ahead of long syncs and always have a few sends kept for them, so they arrive in time even while another addon is catching up.

## [1.3.3] - 2026-11-29

Thanks to **Vichaoss** for this release.

### Changed
- **Profession names show in your language.** Headers, tooltips, the Home tab, guild news, the shopping list and chat messages now name professions as your game does ("Sastrería" on a Spanish client), and search finds them by that name too. Saved data and guild messages still use the English names, so nothing changes for guildmates or the Discord bot.

### Fixed
- **Fewer "The number of messages that can be sent is limited" warnings.** The game limits all addon messages a character sends, not each addon's, so this addon now shares one send budget with Village Command and GuildHold. When guildmates log in, all three reply in turn, instead of all at once, and the game no longer has to refuse any.

## [1.3.1] - 2026-11-28

### Changed
- The guild bank addon is now called **GuildHold** (formerly Guild Bank Toons, then Un-Ninja Bank) in GuildForge's messages and docs. It works as before.

## [1.3.0] - 2026-11-23

Thanks to **Vichaoss** for the fixes in this release.

### Changed
- **Recipe lists travel as recipe IDs instead of names.** Each guildmate's game names them in their own language, so there's nothing to translate, and a full list takes about half the messages (a 60-recipe list: 10 instead of 21).
- **Learning a recipe sends just that change**: one or two messages instead of the whole list (about 20). A guildmate who missed it, or holds an older list, downloads the whole list as before.
- The first time you log in on this version, guildmates' lists download once in the new format.
- `/gf scan` also lists the skills it didn't count as professions.

### Note
- **Guildmates on 1.2.x keep syncing** with you: they still get lists by name, both when they ask and when your list changes while they're online. The update notice from 1.2.3 tells them a new version is out.
- The Discord bot needs no changes: it still reads recipe names.

### Fixed
- **A profession's skill showed as 0 / 0** for a guildmate whose recipes for it were shared. This happened when GuildForge didn't recognise that profession in their skill list, for example a client in another language naming it differently from its spell and window (Cooking on a Spanish client). Their recipe list was also deleted and sent again over and over. Opening that profession's window now fixes it, and it's remembered for later logins. A crafter whose skill wasn't shared shows **?** instead of 0 / 0.
- **Opening a profession could raise a Lua error** ("attempt to index field 'info'"), and **Not known in guild** could show a code like `i250486` instead of a recipe name. This happened since 1.2.3 with a recipe seen under names in two languages whose item the game hadn't loaded yet. Such a recipe is now listed under one of its names.

## [1.2.3] - 2026-11-20

### Added
- **Update notice.** When a guildmate is on a newer GuildForge, you're told once per session in chat, and the bottom of the window shows the new version until you update. Test and development builds never prompt.

### Fixed
- **Trainer recipes, requests and cooldowns across languages.** 1.2.2 brought professions and recipes to every game language; these three still went by name, so a guild mixing languages saw them twice or not at all:
  - A recipe seen at a trainer in another language no longer shows under **Not known in guild** when a guildmate knows it, and one seen at trainers in two languages is listed once, in yours.
  - Requests show in your language, and you're told you can make one even when it was posted in another. (The requester needs 1.2.3 for this.)
  - Cooldowns (Mooncloth, transmutes, Salt Shaker) are shared under one name and shown in yours. On non-English clients, transmutes are now grouped into one entry, as on English ones.

## [1.2.2] - 2026-11-20

Thanks to **Vichaoss** for this release.

### Fixed
- **GuildForge didn't see your professions on a game client in another language** ([#3](https://github.com/TheFrosty02/GuildForge/issues/3)). It only knew the English profession names, so on a Spanish, German or other client it found no professions and shared no recipes. It now recognises professions in every language, and they reach the guild under the same names for everyone.
- On a client in another language, profession ranks bought from a trainer ("Oficial", "Geselle") were saved and shared as recipes, and the crafter tooltip always showed the rank in English. Rank names now come from the game, in your language.
- A recipe list could be sent over and over: a guildmate who checked your list while it was still on its way asked for it again once it had arrived, which started another round. GuildForge now waits for a list that's arriving and skips a request it has just answered.
- Recipes from one profession could also be saved under another (Enchanting under Tailoring) on a client in another language. Opening the profession removes the copy, and guildmates drop it too.

### Changed
- **Guildmates' recipes show in your language**, when they're on 1.2.2 too and have opened that profession since updating. Trainer recipes, cooldowns and requests are still in the language of whoever shared them.
- `/gf scan` also shows your game's language and the professions GuildForge found.

## [1.2.1] - 2026-11-14

### Added
- **Request an amount**: **Request** now opens a small window where you choose how many you need (1 to 99, with − and + buttons) as well as the optional note. It starts at the count on your shopping list, if the recipe is on it. Guildmates on 1.2.0 see the amount too.

### Fixed
- **"Recipe scan … showed fewer recipes than saved" after every craft.** When the profession window shows fewer recipes than you have saved (usually a filter like Have Materials), GuildForge keeps your saved list and says so, but crafting rescans the window, so the message came back with every craft. It now shows once per profession per session, with the counts (the message log still records each one).
- A search left in the box turned Home and All into search results when you went back to them. Clicking a tab now clears the search box.

## [1.2.0] - 2026-11-14

### Added
- **Guild Home**: the window now opens on a Home tab with guild news, who's online with GuildForge and their professions, requests you can make, cooldowns that are ready, and your Request Board and Shopping List at a glance. Searching from Home searches the whole guild.
- **Guild news**: skill milestones (every 25 points), professions taken up, newly learned recipes (marked when they're the first in the guild) and finished requests, worked out from what guildmates already share. A leveling spree within a few hours stays one line. Nothing shows for data you're only catching up on.
- **Request board**: expand a recipe and click **Request** (with an optional note) to ask the guild for it, even when no crafter is online. Guildmates who know the recipe see it under **You can make**, in chat and on the minimap button tooltip; **I'll make it** whispers you and marks it taken for everyone. **Done** takes it down and credits the crafter in guild news. Up to 5 open requests each, closed after 3 days; late logins catch up. `/gf home` and `/gf requests` open the new tabs.
- **Discord bot**: `/requests` lists the request board, and guild news can be posted to a channel (`news_channel_id`).

### Changed
- **Recipes are sorted by skill level**, lowest first, instead of alphabetically. WoW Forever gives the skill where a recipe turns gray, so that's the level used (or the trainer's required skill when that's all GuildForge knows). Each player's levels reach the guild the next time they open that profession; until then their recipes sort last.
- The profession tabs down the side of the window sit a little higher.
- **A calmer window.** Less on screen, nothing removed:
  - **Refresh** and **Sync Guild** are now one **Sync** button.
  - The title area is no longer a second bordered box, so the list gets more room.
  - The bottom bar shows just your guild (and anything still being shared). The sync counters are still in `/gf status`.
  - Recipes only call out **Mats ready**. The red **Missing mats** on nearly every row is gone, and so are the **+** buttons: click anywhere on a recipe to expand it, and an open one stays highlighted.
  - Crafters lose the rank numbers (the list is already in order) and the **Online** text next to the green dot.
  - The All tab and Home use flat rows instead of a bordered box for each profession.
  - Counts read "5" instead of "5 of 5" unless a search or filter is hiding some, and "0 you can craft now" is left out.
- Home's **Online with GuildForge** list shows main professions only, leaving out Cooking, First Aid and Fishing.

### Note
- Guildmates on older versions keep syncing as before, but don't see or answer requests until they update.

## [1.1.3] - 2026-11-07

### Changed
- The number on the GF minimap button is now green, like the online dots in the list, instead of red. It counts guildmates online with GuildForge (you included), and the red looked like unread notifications. Hover the button to see who they are.

## [1.1.2] - 2026-11-06

### Added
- **Guild bank materials** with the Guild Bank Toons addon (optional). When it's installed and your guild has a bank toon or shared guild bank tab, reagent lines show how many the guild bank has (`Guild bank: 120`), and:
  - **Get mats from guild bank** on an expanded recipe asks the bank for what your bags are missing, for as many as are on your shopping list (or one). The Shopping List has the same button for every material still needed.
  - **Craft order via guild bank** on a recipe you don't know has the bank mail the missing materials straight to the crafter GuildForge would ask, and whispers them as usual, saying the mats are coming from the guild bank.
  - The buttons are greyed out, with the reason in their tooltip, when the bank has none of what's missing. Chat tells you what was requested and anything the bank couldn't cover.
  - Without Guild Bank Toons, or in a guild without a bank, none of this shows. It appears as soon as a bank is set up, without a reload.

### Fixed
- The GF minimap button sat on a different ring from other addons' buttons, so it looked pushed into the map. It now uses the same spacing and size as other minimap buttons (those made with LibDBIcon), and follows square minimaps too.

## [1.1.1] - 2026-11-05

### Added
- **Discord bot** (`companion/`, not part of the addon download): a crafting leaderboard that stays up to date in one message, plus `/levels`, `/crafts` and `/leaderboard` commands whose answers only the asker sees and that delete themselves. See the README for setup.

### Fixed
- **Ordinary recipes showed up as cooldowns on WoW Forever** ("20 of 20 ready"). Right after you craft, Forever reports a few seconds of cooldown on every recipe, and GuildForge took each one for a profession cooldown and shared it. Only cooldowns of a minute or more count now, those wrong entries are cleared once, and ones still sent by older versions are ignored. A real cooldown that was already ready (like Mooncloth) shows again the next time it's used.

## [1.1.0] - 2026-11-05

### Added
- **Message log window.** Settings → **Message log** (or `/gf log`) shows everything GuildForge sends and receives, live, plus its chat messages, with times. **Copy** puts it, with your version, game client and name at the top, in a box ready to paste into Discord or a GitHub issue. **Clear** starts it fresh. It keeps the last 500 lines.

### Fixed
- **GuildForge flooded guild addon chat on WoW Forever.** Forever's profession window lists every recipe of a profession, learned or not (262 for Enchanting), and GuildForge shared all the unlearned ones as **Not known in guild**, sending them again whenever a guildmate checked in. Unlearned recipes from your own profession window now only show for you; the shared list comes from trainers again, as on Classic, and a guildmate can ask for it at most once every 10 minutes.
- The unlearned recipes already spread by 1.0.9 and earlier are cleared once, and lists sent by those versions are ignored. Visiting trainers fills the shared list again.

### Changed
- **Not known in guild is sorted by profession skill**, lowest first. Trainer recipes use the skill they need ("Req 75"). WoW Forever doesn't tell addons the skill a recipe needs, so recipes from your profession window use the skill where they turn gray ("Gray at 110"), which gives nearly the same order. `/gf scan` shows the gray level of an unlearned recipe so it can be checked.

### Note
- Everyone should update: 1.1.0 and older versions don't exchange the Not known in guild list.

## [1.0.9] - 2026-11-04

### Fixed
- **Some guildmates on WoW Forever still couldn't see each other** and showed as "version unknown" in `/gf who`. When two characters report different realms, the game adds the realm to the other's name on messages and in the guild roster ("First-Surname-CAMWOWUS2Realm2PvE"), so the names didn't match. GuildForge now reads a Forever name as just the first name and surname. Guildmates still on 1.0.7 are understood too.
- On WoW Forever, messages that wait out an instance or combat no longer pile up: they're dropped while blocked, and GuildForge checks in with the guild as soon as you're out, so everything catches up.
- **Recipes weren't shared when opening a profession on WoW Forever.** Forever's profession window opens before its recipe list loads, so GuildForge read an empty list. It now looks again once the recipes have loaded.

### Changed
- `/gf debug` now also shows whether GuildForge is set up to receive guild messages and how many addon messages have arrived, and message text in it displays correctly. It also lists each saved guildmate's professions and recipe counts, and the summary you share.
- `/gf scan` (with a profession window open) shows what GuildForge can read from the window and saves your recipes.

## [1.0.8] - 2026-11-04

### Fixed
- **Sharing still didn't work on WoW Forever.** Forever doesn't use realms, but each character still reports one, and guildmates' can differ. GuildForge put that realm in every name, so a guildmate reporting another realm looked like a different person and their messages were rejected. On Forever, characters are now known by first name and surname only, and data saved by 1.0.7 is moved over automatically.

### Added
- `/gf debug` shows how GuildForge reads your name, the guild roster and saved members, plus the last messages sent and received, and flags anything it rejects.

## [1.0.7] - 2026-11-04

### Fixed
- **Sharing didn't work on WoW Forever.** Forever writes names as "First-Surname", and GuildForge read the surname as a realm, so it cut every name down to the first name and rejected guildmates' messages as coming from the wrong sender. Characters are now known by first name and surname, and the list shows them as "First Surname". `/gf status` shows the name you're sharing as.

## [1.0.6] - 2026-11-04

### Changed
- **Much faster recipe sharing.** Several recipes now travel in each message instead of one, so a 150-recipe profession reaches the guild with all its reagents in about a minute (62 messages) instead of about five (310 messages).
- **Stays inside WoW's addon message limit.** Every message now waits its turn and goes out at the pace the game allows (a short burst, then about one per second), so the game no longer refuses messages, even in a big guild when someone logs in and catches up with everyone.

### Note
- Everyone in the guild should update: GuildForge 1.0.5 and earlier can't read the new packed recipe lists, so they won't receive recipes from 1.0.6 players until they update. 1.0.6 still reads lists from older versions.

## [1.0.5] - 2026-11-04

### Fixed
- **Dropping a profession now clears it.** If someone unlearns a profession, its recipes and cooldowns are removed for them and for the whole guild, so they no longer show up as a crafter of something they can't make. Guildmates who were offline catch up the next time they and that player are online together.
- Profession and skill changes made less than 15 seconds after the last update were never shared until the next login. They're now sent as soon as the 15 seconds are up.
- A profession update that lost part of itself on the way could make guildmates think a profession was dropped. Incomplete updates are now ignored.

## [1.0.4] - 2026-11-03

### Fixed
- Profession ranks from trainers (like **Apprentice Cook** and **Journeyman Cook**) showed up in **Not known in guild** as if they were recipes. They're no longer saved or shared, and ones already saved are cleared.

### Changed
- **Not known in guild** is now a simple list: each recipe shows its icon, name and the skill it needs. Nobody in the guild knows these yet, so there were never reagents to show, and the list no longer does the extra work of checking your bags for them.

## [1.0.3] - 2026-11-02

### Fixed
- **Nothing was being shared on Classic Era.** A check meant to pause messages while WoW Forever blocks addon chat misread Classic's answer, so every message waited forever. Messages now only wait in instances or combat, when the game really says chat is blocked. `/gf status` shows whether sending is being held.
- Guildmates' data never arrived on realms whose names contain an apostrophe or other punctuation (like Nek'Rosh): every guild message was rejected as coming from the wrong sender.

## [1.0.2] - 2026-11-02

### Changed
- The window title now just says **GuildForge**; the version number moved to the bottom of the Settings panel.

## [1.0.1] - 2026-11-02

### Changed
- Re-release of 1.0.0 with no changes to the addon.

## [1.0.0] - 2026-11-02

First release. **Your guild's professions, all in one place.** GuildForge shares every member's professions and known recipes over hidden guild addon messages, so you can see who can craft what, what it takes, and whether you already have the mats, without spamming guild chat.

Built for **WoW Forever**, and also works on **Classic Era**.

### Features
- **Every profession at a glance.** Spellbook-style tabs with crafter counts, recipe counts and the top crafter for each profession.
- **Crafters, ranked and live.** Skill bars by rank, green dots for who's online, and when offline crafters were last seen.
- **Recipes with reagents.** Icons, item quality, who can craft it, and whether you have the mats in your bags (plus your bank).
- **Ask a crafter.** One click whispers the best online crafter with the item link and the mats you already have.
- **Shopping list.** Queue recipes and get one combined materials list, with "need 4 more" on item tooltips everywhere, including the auction house.
- **Item tooltips.** See which guildmates craft an item and which recipes use it.
- **Cooldowns.** Mooncloth, transmutes and the Salt Shaker are tracked and shared with the guild.
- **Not known in guild.** Recipes seen at trainers that nobody in the guild has learned yet, filled in by everyone's trainer visits.
- **Search everything:** recipes, crafters, professions and reagents, plus a **Have mats** filter.
- **Light on guild chat.** One short summary per player when you log in; only data that changed is downloaded. Built to handle large guilds.
- **WoW Forever ready.** Supports first and last names, holds messages while the game blocks addon chat (like combat in instances), and appears in Esc → Options → AddOns.
- **Settings:** minimap button, item tooltips, sync on login, quiet mode, window scale, re-share your recipes, and **Clear my data** to download everything fresh.

### Getting started
1. Click the **GF** minimap button or type `/gf`.
2. Open each of your professions once so GuildForge can share your recipes.
3. Visit trainers to fill in **Not known in guild**.

Your guildmates need GuildForge too: the more people running it, the more complete the guild's list gets.

### Known notes
- WoW Forever support is built against the beta (interface 16001). If launch changes it, an update will follow quickly.
- Found a bug or have an idea? Open an issue on [GitHub](https://github.com/TheFrosty02/GuildForge/issues).
