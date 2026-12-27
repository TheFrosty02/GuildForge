"""Smoke tests for GuildForge in a stand-in WoW environment (tests/mockwow.lua).

Runs the addon with WoW's Lua version (5.1, through lupa) to catch what a syntax check can't:
the 200-local limit, errors at load or login, and sync between players over a simulated
guild channel. Not part of the addon download (.pkgmeta ignores tests/).

    python3 -m venv .venv && .venv/bin/pip install lupa
    .venv/bin/python tests/run_tests.py            # or pass another GuildForge.lua to test it
"""
import os
import re
import subprocess
import sys

import lupa.lua51 as lua51

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON_PATH = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, '..', 'GuildForge.lua')
ADDON = open(ADDON_PATH, encoding='utf-8').read()
# Every Lua file GuildForge.toc loads, in order; the file under test stands in for GuildForge.lua.
ADDON_FILES = []
for _line in open(os.path.join(HERE, '..', 'GuildForge.toc'), encoding='utf-8'):
    _line = _line.strip()
    if _line.endswith('.lua'):
        _path = os.path.join(HERE, '..', *_line.split('\\'))
        ADDON_FILES.append((_line, ADDON if _line == 'GuildForge.lua' else open(_path, encoding='utf-8').read()))
MOCK = open(os.path.join(HERE, 'mockwow.lua'), encoding='utf-8').read()
failures = []
# The game's spell and item names, which every client knows: filled as mock clients scan recipes (mockwow.lua).
SHARED_SPELLS, SHARED_ITEMS = {}, {}


def _register(table):
    return lambda key, name: table.setdefault(int(key), name)


def _ids(table, base):
    """IDs for mock recipes and items, one per English name, sized like the game's (spells from 10000)."""
    ids = {}

    def get(name):
        if name not in ids:
            ids[name] = base + len(ids)
            table[ids[name]] = name
        return ids[name]
    return get


def _lookup(table):
    return lambda key: table.get(int(key)) if key is not None else None


SPELL_ID, ITEM_ID = _ids(SHARED_SPELLS, 10000), _ids(SHARED_ITEMS, 20000)


def check(name, ok, detail=''):
    print(('PASS ' if ok else 'FAIL ') + name + ('' if ok else '  ' + detail))
    if not ok:
        failures.append(name)


class Player:
    """One WoW client running GuildForge."""

    def __init__(self, name, skill, recipes, realm='Living Flame', restricted=None, folder='GuildForge', setup='',
                 surname=None, source=None):
        self.name, self.realm = name, realm
        # Forever puts "First-Surname" on messages, with no realm.
        self.header = name + '-' + surname if surname else None
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        g = self.lua.globals()
        g.PLAYER, g.REALM, g.ADDON_FOLDER = name, realm, folder
        g.PY_REGISTER, g.PY_LOOKUP, g.PY_SPELL_ID = _register(SHARED_SPELLS), _lookup(SHARED_SPELLS), SPELL_ID
        g.PY_LOOKUP_ITEM, g.PY_ITEM_ID = _lookup(SHARED_ITEMS), ITEM_ID
        if surname:
            g.SURNAME, g.INTERFACE = surname, 16001
        g.SKILL = self.lua.table(*skill)
        g.TS_RECIPES = self.lua.table(*recipes)
        if restricted is not None:
            g.CHAT_RESTRICTED = restricted
        self.lua.execute(MOCK)
        if setup:
            self.lua.execute(setup)
        loader = self.lua.eval('function(src,name,folder) local c,e=loadstring(src,"@"..name); if not c then error(e,0) end; GF_NS=GF_NS or {}; c(folder,GF_NS) end')
        # The files the TOC lists, in order (translations first); an older version's single file on its own.
        for name, text in ([('GuildForge.lua', source)] if source else ADDON_FILES):
            loader(text, name, folder)

    def fire(self, *args):
        self.lua.globals().GF_TEST_fire(*args)

    def step(self, dt=0.3):
        g = self.lua.globals()
        g.GF_TEST_timers()
        g.GF_TEST_tick(dt)

    def view(self, who):
        info = self.lua.globals().GF_TEST_members()[who]
        return None if info is None else (info.profNames, info.recipeProfs, info.cooldowns)

    def swap_profession(self, skill, recipes):
        g = self.lua.globals()
        g.SKILL = self.lua.table(*skill)
        g.TS_RECIPES = self.lua.table(*recipes)
        g.TS_COOLDOWNS = self.lua.table()
        self.fire('SKILL_LINES_CHANGED')

    def members(self):
        table = self.lua.globals().GF_TEST_members()
        return {k: (v.profs, v.recipes) for k, v in table.items()}

    def printed(self, text):
        return [m for m in self.lua.globals().PRINTED.values() if text in m]


PRINTS = "PRINTED={}; print=function(s) PRINTED[#PRINTED+1]=s end;"


def deliver(players, log=None):
    """Guild channel: every message reaches every player, sender included, with a packed realm."""
    moved = 0
    for sender in players:
        outbox = sender.lua.globals().GF_TEST_outbox()
        for i in range(1, len(outbox) + 1):
            prefix, msg = outbox[i][1], outbox[i][2]
            if log is not None:
                log.append((sender.name, prefix, msg))
            packed_realm = ''.join(ch for ch in sender.realm if ch.isalnum())
            for player in players:
                header = sender.header or sender.name + '-' + packed_realm
                # Forever adds the sender's realm when it differs from the receiver's.
                if sender.header and player.realm != sender.realm:
                    header += '-' + packed_realm
                player.fire('CHAT_MSG_ADDON', prefix, msg, 'GUILD', header)
            moved += 1
    return moved


def run(players, steps=400, log=None):
    sent = 0
    for _ in range(steps):
        for p in players:
            p.step()
        sent += deliver(players, log)
    return sent


def old_source(tag='v1.3.4'):
    """GuildForge as released before 1.4.0, from git history, for the comparisons below."""
    try:
        return subprocess.run(['git', 'show', tag + ':GuildForge.lua'], cwd=HERE, capture_output=True, check=True,
                              text=True, encoding='utf-8').stdout
    except Exception:  # noqa: BLE001
        return None


def details_got(player, prof):
    """How many recipes' reagents arrived from guildmates."""
    return player.lua.eval('function(p) local n=0 for _,i in pairs(GuildForgeDB.recipeInfo[p] or {}) do if i.got then n=n+1 end end return n end')(prof)


def test_load(folder):
    try:
        p = Player('Arcbinky', ['First Aid', 9, 75], ['Linen Bandage'], folder=folder)
        p.fire('PLAYER_LOGIN')
        run([p], steps=20)
        p.fire('GUILD_ROSTER_UPDATE')
        g = p.lua.globals()
        g.SlashCmdList.GUILDFORGE('')
        g.SlashCmdList.GUILDFORGE('settings')
        run([p], steps=5)
        p.fire('PLAYER_LOGOUT')
        check('loads, logs in and opens (folder %s)' % folder, g.GuildForgeWindow is not None and g.GuildForgeMinimapButton is not None)
    except Exception as e:  # noqa: BLE001 - report any Lua error as a failure
        check('loads, logs in and opens (folder %s)' % folder, False, str(e).splitlines()[0])


def test_encoding():
    # Base 36 on the wire, back to the same IDs; anything malformed is refused.
    a = Player('Arcbinky', ['First Aid', 9, 75], [])
    ok = a.lua.execute("""local GF=GF_NS
      for _,n in ipairs({1,35,36,3915,18560,999999,16777212,1762100000}) do if GF.dec(GF.enc(n))~=n then return 'number '..n end end
      for _,t in ipairs({'3915','i2996','18560'}) do if GF.decTok(GF.encTok(t))~=t then return 'id '..t end end
      return GF.enc(3915)=='30r' and GF.encTok('i2996')=='@2b8' and GF.encProf('Tailoring')=='5h'
        and GF.dec('')==nil and GF.dec('A1')==nil and GF.decTok('@')==nil and GF.decTok('0')==nil and GF.decProf('zz')==nil""")
    check('wire format: base 36 numbers and recipe IDs round-trip', ok is True, str(ok))


def two_players(realm='Living Flame', restricted=None, late=False):
    a = Player('Arcbinky', ['First Aid', 9, 75], ['Linen Bandage'], realm, restricted)
    a.fire('PLAYER_LOGIN')
    a.fire('TRADE_SKILL_SHOW')
    if late:
        run([a], steps=200)
    b = Player('Fortbek', ['Tailoring', 24, 75], ['Bolt of Linen Cloth', 'Brown Linen Shirt'], realm, restricted)
    b.fire('PLAYER_LOGIN')
    if not late:
        b.fire('TRADE_SKILL_SHOW')
    sent = run([a, b])
    return a.members(), b.members(), sent


def test_sync(label, **kw):
    seen_by_a, seen_by_b, sent = two_players(**kw)
    b_recipes = 0 if kw.get('late') else 2
    ok = seen_by_b.get('Arcbinky') == (1, 1) and seen_by_a.get('Fortbek') == (1, b_recipes)
    check('sync: ' + label, ok, 'A sees %s, B sees %s, %d messages' % (seen_by_a, seen_by_b, sent))


def test_reset():
    # 1.4.0 starts fresh once: everything saved before is cleared except settings, and it says so.
    saved = PRINTS + r'''
      GuildForgeDB={settings={scale=1.2,quiet=true},minimap={angle=90,hide=true},ui={tab='Tailoring',matsOnly=true},
        recipeInfo={Cooking={['Spiced Wolf Meat']={reagents={}}}},shopping={['Tailoring|Bolt of Linen Cloth']=2},
        guilds={['Hidden Leaf - Living Flame']={members={['Fortbek-Living Flame']={professions={{name='Tailoring',rank=1,max=75}},
          recipes={Tailoring={'Bolt of Linen Cloth'}}}},news={{who='x',kind='took',prof='Tailoring'}}}}}
      GuildForgeNames={recipes={['1']='x'}}'''
    a = Player('Arcbinky', ['Cooking', 20, 75], [], setup=saved)
    a.fire('PLAYER_LOGIN')
    db = a.lua.globals().GuildForgeDB
    guild = db.guilds['Hidden Leaf - Living Flame']
    kept = db.schema == 4 and db.settings.scale == 1.2 and db.settings.quiet and db.minimap.angle == 90 \
        and db.minimap.hide and db.ui.tab == 'Tailoring' and db.ui.matsOnly
    cleared = db.recipeInfo.Cooking is None and a.lua.eval('next(GuildForgeDB.shopping)') is None \
        and guild.members['Fortbek-Living Flame'] is None and guild.news is None \
        and a.lua.globals().GuildForgeNames.recipes is None
    told = len(a.printed('started fresh')) == 1
    check('1.4.0 reset: data cleared once, settings kept, and the player is told', kept and cleared and told,
          'kept=%s cleared=%s told=%s' % (kept, cleared, told))
    # Saved again by 1.4.0, it loads as it is; a new install hears nothing about a reset.
    a.lua.execute("GuildForgeDB.shopping['Tailoring|123']=1; GF_NS.initDB()")
    fresh = Player('Fortbek', ['Cooking', 20, 75], [], setup=PRINTS)
    fresh.fire('PLAYER_LOGIN')
    check('1.4.0 reset: only once, and a new install hears nothing about it',
          a.lua.eval("GuildForgeDB.shopping['Tailoring|123']") == 1 and not fresh.printed('started fresh'),
          str(fresh.printed('fresh')))


TRAINER_SETUP = r'''
  SERVICES={
    {'Apprentice Cook','','available',0}, {'Journeyman Cook','','unavailable',50},
    {'Cooking','Expert','unavailable',125}, {'Spider Sausage','','unavailable',200},
    {'Herb Baked Egg','','used',1},
  }
  function GetNumTrainerServices() return #SERVICES end
  function GetTrainerServiceInfo(i) local s=SERVICES[i]; return s[1],s[2],s[3] end
  function GetTrainerServiceSkillLine() return 'Cooking' end
  function GetTrainerServiceSkillReq(i) return 'Cooking',SERVICES[i][4],true end
  function GetTrainerServiceNumReagents() return 0 end
  function GetTrainerServiceIcon() return 1 end
  -- Recipes name the food they make; profession ranks make nothing.
  function GetTrainerServiceItemLink(i)
    local n=SERVICES[i][1]
    if n:find('Cook') then return nil end
    return '|Hitem:'..MOCK_ITEM(n)..'::|h['..n..']|h'
  end
'''


def test_trainer():
    p = Player('Arcbinky', ['Cooking', 60, 75], ['Herb Baked Egg'], setup=TRAINER_SETUP)
    p.fire('PLAYER_LOGIN')
    p.fire('TRADE_SKILL_SHOW')
    run([p], steps=20)
    p.fire('TRAINER_SHOW')
    run([p], steps=5)
    saved = p.lua.execute('''local out={} for tok,info in pairs(GuildForgeDB.recipeInfo.Cooking) do
        if info.source=='Trainer' then out[#out+1]=GF_NS.recipeName('Cooking',tok) end end
      table.sort(out) return table.concat(out,', ')''')
    check('trainer: recipes saved by the item they make, rank upgrades skipped', saved == 'Herb Baked Egg, Spider Sausage', saved)
    unknown = list(p.lua.globals().GF_TEST_unknown('Cooking').values())
    check('trainer: a recipe you know (by its spell) is not "unknown" at the trainer (by its item)',
          unknown == ['Spider Sausage'], str(unknown))
    # Draw the Cooking tab with a search, which opens every section, so the Not known rows render.
    try:
        rows = p.lua.execute('''SlashCmdList.GUILDFORGE('')
          for _,f in ipairs(frames) do
            if f.__kind=='CheckButton' and rawget(f,'name')=='Cooking' then f.__scripts.OnClick(f) end
          end
          for _,f in ipairs(frames) do
            if f.__kind=='EditBox' and f.__scripts.OnTextChanged then f:SetText('sausage'); f.__scripts.OnTextChanged(f) end
          end
          local names={}
          for _,f in ipairs(frames) do
            local label=rawget(f,'name')
            if f.__kind=='Button' and f.__shown and type(label)=='table' and tostring(rawget(label,'__text')):find('Spider Sausage',1,true) then names[#names+1]=label.__text end
          end
          return #names''')
        check('trainer: Not known in guild draws as a plain list', rows == 1, '%d Spider Sausage rows' % rows)
    except Exception as e:  # noqa: BLE001
        check('trainer: Not known in guild draws as a plain list', False, str(e).splitlines()[0])


TRAINER_SPELL_SETUP = r'''
  -- Forever's trainer names each row's spell in its tooltip data. Both mortars make the same item, and the
  -- spanner is named differently from what it makes.
  SERVICES={
    {'Goblin Mortar','Goblin Mortar',75}, {'The Mortar: Reloaded','Goblin Mortar',100},
    {'Arclight Spanner','Spanner',50},
  }
  ITEM_NAMES[MOCK_ITEM('Spanner')]='Spanner'
  function GetNumTrainerServices() return #SERVICES end
  function GetTrainerServiceInfo(i) return SERVICES[i][1],'','unavailable' end
  function GetTrainerServiceSkillLine() return 'Engineering' end
  function GetTrainerServiceSkillReq(i) return 'Engineering',SERVICES[i][3],true end
  function GetTrainerServiceNumReagents() return 0 end
  function GetTrainerServiceIcon() return 1 end
  function GetTrainerServiceItemLink(i) local n=SERVICES[i][2]; return '|Hitem:'..MOCK_ITEM(n)..'::|h['..n..']|h' end
  C_TooltipInfo={GetTrainerService=function(i) return {id=MOCK_SPELL(SERVICES[i][1]),type=0} end}
'''


def test_trainer_spells():
    p = Player('Arcbinky', ['Engineering', 150, 225], ['Goblin Mortar'], setup=TRAINER_SPELL_SETUP)
    p.fire('PLAYER_LOGIN')
    p.fire('TRADE_SKILL_SHOW')
    run([p], steps=20)
    p.fire('TRAINER_SHOW')
    run([p], steps=5)
    saved = p.lua.execute('''local out={} for tok,info in pairs(GuildForgeDB.recipeInfo.Engineering) do
        if info.source=='Trainer' then out[#out+1]=tok:match('^%d+$') and 'spell' or tok end end
      table.sort(out) return table.concat(out,', ')''')
    check('trainer spells: Forever trainer recipes are saved by their spell', saved == 'spell, spell, spell', saved)
    unknown = list(p.lua.globals().GF_TEST_unknown('Engineering').values())
    check('trainer spells: a recipe making the same item as one you know still shows, named by its spell',
          unknown == ['Arclight Spanner', 'The Mortar: Reloaded'], str(unknown))


RECEIVER_SCHEMATICS = r'''
  -- Forever looks up what a recipe makes; until the game is ready it answers nothing.
  SCHEMATIC_READY=false
  C_TradeSkillUI={GetRecipeSchematic=function(id)
    if not SCHEMATIC_READY then return nil end
    local out={[MOCK_SPELL('Goblin Mortar')]=MOCK_ITEM('Goblin Mortar'),[MOCK_SPELL('The Mortar: Reloaded')]=MOCK_ITEM('Goblin Mortar'),
      [MOCK_SPELL('Arclight Spanner')]=MOCK_ITEM('Spanner')}
    return {outputItemID=out[id],reagentSlotSchematics={}}
  end}
'''


def test_trainer_spells_received():
    roster = "ROSTER={{'Arc Binky',true},{'Krystal Clear',true}}"
    realm = 'CAMWOW US2 Realm 1 PvE'
    a = Player('Arc', ['Engineering', 150, 225], ['Goblin Mortar'], realm, setup=roster + TRAINER_SPELL_SETUP, surname='Binky')
    b = Player('Krystal', ['Tailoring', 10, 75], ['Bolt of Linen Cloth'], realm, setup=roster + RECEIVER_SCHEMATICS, surname='Clear')
    for p in (a, b):
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
    run([a, b], steps=40)
    a.fire('TRAINER_SHOW')
    run([a, b], steps=40)
    links = """(function() local out={} for tok,info in pairs(GuildForgeDB.recipeInfo.Engineering or {}) do
      if info.source=='Trainer' then out[#out+1]=GF_NS.recipeName('Engineering',tok)..'='..(info.link:sub(1,1)=='i' and
        (GetItemInfo(tonumber(info.link:sub(2))) or info.link) or 'spell') end end
      table.sort(out) return table.concat(out,', ') end)()"""
    before = b.lua.eval(links)
    # The game answers later (a profession window opens, or the pass after login): the items fill in.
    b.lua.globals().SCHEMATIC_READY = True
    b.lua.execute('GF_NS.fillTrainerItems()')
    after = b.lua.eval(links)
    unknown = sorted(b.lua.globals().GF_TEST_unknown('Engineering').values())
    check('trainer spells: a guildmate fills in the item each recipe makes, once the game can say',
          # Goblin Mortar already has its item: Arc knows it and shared its details.
          before == 'Arclight Spanner=spell, Goblin Mortar=Goblin Mortar, The Mortar: Reloaded=spell'
          and after == 'Arclight Spanner=Spanner, Goblin Mortar=Goblin Mortar, The Mortar: Reloaded=Goblin Mortar'
          and unknown == ['Arclight Spanner', 'The Mortar: Reloaded'], '%s | %s | %s' % (before, after, unknown))
    # A recipe that makes no item (an enchant) keeps its spell link and isn't asked about again.
    kept = b.lua.eval("""(function() GuildForgeDB.recipeInfo.Enchanting=GuildForgeDB.recipeInfo.Enchanting or {}
      GuildForgeDB.recipeInfo.Enchanting['7418']={link='e7418',source='Trainer',remote=true,reagents={}}
      GF_NS.fillTrainerItems() local i=GuildForgeDB.recipeInfo.Enchanting['7418']
      return i.link..'|'..tostring(i.itemChecked) end)()""")
    check('trainer spells: an enchant keeps its spell link', kept == 'e7418|true', kept)

def test_profession_swap(offline):
    label = 'profession swap while the guildmate is ' + ('offline' if offline else 'online')
    a = Player('Arcbinky', ['First Aid', 9, 75], ['Linen Bandage'])
    b = Player('Fortbek', ['Tailoring', 250, 300], ['Bolt of Linen Cloth', 'Mooncloth'],
               setup="TS_COOLDOWNS={Mooncloth=7200}")
    for p in (a, b):
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
    run([a, b])
    before = a.view('Fortbek')
    b.swap_profession(['Leatherworking', 1, 75], ['Light Armor Kit'])
    b.fire('TRADE_SKILL_SHOW')
    if offline:
        run([b], steps=200)                    # Arcbinky misses all of it
        stale = a.view('Fortbek')
        a.lua.globals().SlashCmdList.GUILDFORGE('sync')   # Arcbinky comes back and syncs
    run([a, b])
    after = a.view('Fortbek')
    expected = ('Leatherworking', 'Leatherworking', '')
    ok = before == ('Tailoring', 'Tailoring', 'Mooncloth') and after == expected and (not offline or stale == before)
    check(label, ok, 'before %s, after %s' % (before, after))


BIG_RECIPES = ['%s of the %s %s' % (a, b, c)
               for a in ['Pattern', 'Formula', 'Plans', 'Schematic', 'Recipe']
               for b in ['Ancient', 'Burning', 'Frozen', 'Shadow', 'Radiant', 'Gilded']
               for c in ['Ward', 'Edge', 'Veil', 'Crown', 'Mantle']]


def throttled(players):
    return sum(int(p.lua.globals().THROTTLED or 0) for p in players)


def test_big_profession():
    a = Player('Arcbinky', ['Tailoring', 300, 300], BIG_RECIPES)
    b = Player('Fortbek', ['First Aid', 9, 75], ['Linen Bandage'])
    for p in (a, b):
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
    seconds = None
    for step in range(2000):
        for p in (a, b):
            p.step()
        deliver([a, b])
        got = b.lua.globals().GF_TEST_members()['Arcbinky']
        if got and got.recipes == len(BIG_RECIPES) and details_got(b, 'Tailoring') == len(BIG_RECIPES):
            seconds = (step + 1) * 0.3
            break
    sent = int(a.lua.globals().SENT_COUNT or 0)
    ok = seconds is not None and throttled([a, b]) == 0 and sent < 40
    check('150-recipe profession arrives with reagents, nothing refused', ok,
          'took %s s, %d messages sent, %d refused' % (seconds, sent, throttled([a, b])))
    print('     150 recipes with reagents: %d messages, %.0f seconds' % (sent, seconds or -1))


def test_big_guild():
    names = ['Member%02d' % i for i in range(12)]
    roster = 'ROSTER={' + ','.join("{'%s',true}" % n for n in names) + '}'
    profs = ['Alchemy', 'Blacksmithing', 'Enchanting', 'Engineering', 'Leatherworking', 'Tailoring']
    players = []
    for i, n in enumerate(names[:-1]):
        p = Player(n, [profs[i % len(profs)], 100, 150], ['Recipe %d-%d' % (i, k) for k in range(20)], setup=roster)
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
        players.append(p)
    run(players, steps=300)
    late = Player(names[-1], ['Cooking', 50, 75], ['Spiced Wolf Meat'], setup=roster)
    late.fire('PLAYER_LOGIN')
    players.append(late)
    run(players, steps=600)
    seen = late.members()
    complete = all(seen.get(n) == (1, 20) for n in names[:-1])
    reagents = sum(details_got(late, prof) for prof in profs)
    check('12-player guild: a late login downloads everyone with reagents, nothing refused',
          complete and reagents == 220 and throttled(players) == 0,
          'complete=%s, reagents=%d, refused=%d' % (complete, reagents, throttled(players)))


def test_reagents_asked_once():
    # Three tailors know the same 20 recipes. A guildmate logging in asks for their reagents once, and they're
    # answered once, however many crafters share them.
    recipes = ['Shared Cloth Item %02d' % i for i in range(20)]
    names = ['Kota', 'Bob', 'Cara', 'Dave']
    roster = 'ROSTER={' + ','.join("{'%s',true}" % n for n in names) + '}'
    players = []
    for n in names[:3]:
        p = Player(n, ['Tailoring', 100, 150], recipes, setup=roster)
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
        players.append(p)
    run(players, steps=200)
    dave = Player('Dave', ['Mining', 50, 75], [], setup=roster)
    dave.fire('PLAYER_LOGIN')
    players.append(dave)
    log = []
    run(players, steps=400, log=log)
    asks = [m for _, _, m in log if m.startswith('N|')]
    answered = sum(m.split('|', 3)[3].count('^') + 1 for _, _, m in log if m.startswith('D|'))
    got = dave.members()
    ok = all(got.get(n) == (1, 20) for n in names[:3]) and details_got(dave, 'Tailoring') == 20 \
        and len(asks) == 1 and answered == 20
    check('reagents on request: asked once and answered once for the whole guild', ok,
          'Dave sees %s; %d asks, %d reagent entries sent' % (got, len(asks), answered))


def test_forever_surnames():
    roster = "ROSTER={{'Kota-Fields',true},{'Bob-Smith',true}}"
    # Forever doesn't use realms, but each client still reports one, and guildmates' can differ.
    # Kota also starts with data saved by 1.0.7, which 1.4.0 clears.
    saved = roster + r'''
      GuildForgeDB={guilds={['Hidden Leaf - CAMWOW US2 Realm 1 PvE']={members={
        ['Kota Fields-CAMWOW US2 Realm 1 PvE']={professions={},updated=1,recipes={}},
        ['Bob Smith-CAMWOW US2 Realm 1 PvE']={professions={},updated=1,recipes={}}}}}}'''
    a = Player('Kota', ['First Aid', 9, 75], ['Linen Bandage'], 'CAMWOW US2 Realm 1 PvE', setup=saved, surname='Fields')
    b = Player('Bob', ['Tailoring', 24, 75], ['Bolt of Linen Cloth', 'Brown Linen Shirt'], 'CAMWOW US2 Realm 2 PvE',
               setup=roster, surname='Smith')
    for p in (a, b):
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
    run([a, b])
    for p in (a, b):
        p.fire('GUILD_ROSTER_UPDATE')
    run([a, b], steps=5)
    seen_by_a = list(a.lua.globals().GF_TEST_names().values())
    ok = seen_by_a == ['Bob Smith', 'Kota Fields'] and b.members().get('Kota Fields') == (1, 1) \
        and a.members().get('Bob Smith') == (1, 2)
    guilds = sorted(a.lua.globals().GuildForgeDB.guilds.keys())
    ok = ok and guilds == ['Hidden Leaf']
    check('Forever: surnames kept, realms ignored, old saved data cleared', ok,
          'A has %s / %s, B has %s, guilds %s' % (seen_by_a, a.members(), b.members(), guilds))


def test_forever_mixed_realms():
    # Each roster lists the others with their realm when it differs from the viewer's own.
    def roster(me):
        entries = []
        for name, realm in people:
            packed = '' if realm == me else '-' + ''.join(ch for ch in realm if ch.isalnum())
            entries.append("{'%s%s',true}" % (name, packed))
        return 'ROSTER={' + ','.join(entries) + '}'
    people = [('Kota-Arkbinky', 'CAMWOW US2 Realm 1 PvE'), ('Bob-Smith', 'CAMWOW US2 Realm 2 PvE'),
              ('Amara-Ironbraid', 'CAMWOW US2 Realm 2 PvE')]
    a = Player('Kota', ['First Aid', 9, 75], ['Linen Bandage'], people[0][1], setup=roster(people[0][1]), surname='Arkbinky')
    b = Player('Bob', ['Tailoring', 24, 75], ['Bolt of Linen Cloth', 'Brown Linen Shirt'], people[1][1],
               setup=roster(people[1][1]), surname='Smith')
    c = Player('Amara', ['Cooking', 30, 75], ['Spiced Wolf Meat'], people[2][1], setup=roster(people[2][1]), surname='Ironbraid')
    for p in (a, b, c):
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
    run([a, b, c])
    for p in (a, b, c):
        p.fire('GUILD_ROSTER_UPDATE')
    run([a, b, c], steps=5)
    seen_a, seen_b = a.members(), b.members()
    ok = seen_a.get('Bob Smith') == (1, 2) and seen_b.get('Kota Arkbinky') == (1, 1) \
        and seen_a.get('Amara Ironbraid') == (1, 1) and seen_b.get('Amara Ironbraid') == (1, 1)
    check('Forever: realm-tagged senders and roster', ok, 'Kota sees %s, Bob sees %s' % (seen_a, seen_b))


def test_forever_restricted():
    # Forever answers "restricted" with true almost everywhere while messages still arrive, so that alone
    # must not stop sharing. Inside an instance it does: messages wait, then everything syncs on leaving.
    roster = "ROSTER={{'Kota Arkbinky',true},{'Bob Smith',true}}"
    realm = 'CAMWOW US2 Realm 1 PvE'
    a = Player('Kota', ['First Aid', 9, 75], ['Linen Bandage'], realm, restricted=True, setup=roster, surname='Arkbinky')
    b = Player('Bob', ['Tailoring', 24, 75], ['Bolt of Linen Cloth', 'Brown Linen Shirt'], realm, restricted=True,
               setup=roster, surname='Smith')
    for p in (a, b):
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
    run([a, b])
    open_world = b.members().get('Kota Arkbinky') == (1, 1) and a.members().get('Bob Smith') == (1, 2)
    check('Forever: "restricted" outside instances does not stop sharing', open_world,
          'Bob sees %s; Kota sees %s' % (b.members(), a.members()))

    c = Player('Amara', ['Cooking', 30, 75], ['Spiced Wolf Meat'], realm, restricted=True,
               setup="IN_INSTANCE=true ROSTER={{'Amara Ironbraid',true},{'Bob Smith',true}}", surname='Ironbraid')
    c.fire('PLAYER_LOGIN')
    c.fire('TRADE_SKILL_SHOW')
    run([b, c])
    sent_inside = c.lua.eval('SENT_COUNT or 0')
    c.lua.globals().IN_INSTANCE = False
    run([b, c])
    check('Forever: held in an instance, full sync after leaving',
          sent_inside == 0 and b.members().get('Amara Ironbraid') == (1, 1),
          'sent inside=%d; Bob sees %s' % (sent_inside, b.members()))


MODERN_PROFESSIONS = r'''
  -- Forever's profession window: no GetTradeSkillInfo; C_TradeSkillUI lists recipes only once loaded.
  GetTradeSkillInfo=nil; GetNumTradeSkills=nil; GetTradeSkillLine=nil
  LOADED=false
  local names={[101]='Enchant Bracer - Minor Health',[102]='Runed Copper Rod',[103]='Enchant Chest - Minor Mana',
    [104]='Enchant Bracer - Minor Stamina',[105]='Enchant Cloak - Minor Agility',[106]='Lesser Magic Wand'}
  -- Recipe IDs are the recipes' spells, which every client can name.
  for id,n in pairs(names) do SPELL_NAMES[id]=n; if PY_REGISTER then PY_REGISTER(id,n) end end
  GRAY={[101]=45,[102]=20,[103]=60,[104]=130,[105]=110}
  C_TradeSkillUI={
    GetBaseProfessionInfo=function() return {professionName='Enchanting'} end,
    IsTradeSkillLinked=function() return false end, IsTradeSkillGuild=function() return false end,
    GetAllRecipeIDs=function() if not LOADED then return {} end return {101,102,103,104,105,106} end,
    GetRecipeInfo=function(id) return {name=names[id],learned=id<103,icon=1,maxTrivialLevel=GRAY[id]} end,
    GetRecipeSchematic=function(id) return {outputItemID=id==102 and 6218 or nil,reagentSlotSchematics={}} end,
    -- Right after crafting every recipe reports the global cooldown; 102 also has a real one.
    GetRecipeCooldown=function(id) if id==102 and REAL_CD then return REAL_CD end return 1.4 end,
  }
'''


def test_forever_profession_window():
    roster = "ROSTER={{'Kota Arkbinky',true},{'Krystal Clear',true}}"
    realm = 'CAMWOW US2 Realm 1 PvE'
    a = Player('Kota', ['Enchanting', 5, 75], [], realm, setup=roster + MODERN_PROFESSIONS, surname='Arkbinky')
    b = Player('Krystal', ['Tailoring', 10, 75], ['Bolt of Linen Cloth'], realm, setup=roster, surname='Clear')
    for p in (a, b):
        p.fire('PLAYER_LOGIN')
    run([a, b], steps=40)
    a.fire('TRADE_SKILL_SHOW')
    for _ in range(3):  # the first scan, 0.3 s in, sees an empty list
        a.step()
    a.lua.globals().LOADED = True
    run([a, b])
    check('Forever: recipes that load after the profession window opens are still shared',
          b.members().get('Kota Arkbinky') == (1, 2), 'Krystal sees %s' % b.members())
    order = b.lua.execute("local _,r=GF_NS.gather('Enchanting'); local t={} for i,x in ipairs(r) do t[i]=x.name end return table.concat(t,',')")
    check('Forever: recipe levels are shared and guildmates sort by them',
          order == 'Runed Copper Rod,Enchant Bracer - Minor Health', 'Krystal sees %s' % order)

    # The unlearned recipes show in Kota's own Not known list but aren't shared, so check-ins send no trainer list.
    def catalog(p):
        text = p.lua.execute("""local out={}
          for tok,i in pairs(GuildForgeDB.recipeInfo.Enchanting or {}) do if i.source then out[#out+1]=GF_NS.recipeName('Enchanting',tok) end end
          table.sort(out) return table.concat(out,'|')""")
        return text.split('|') if text else []
    sent = 0
    for _ in range(3):
        b.lua.globals().SlashCmdList.GUILDFORGE('sync')
        a.lua.globals().SlashCmdList.GUILDFORGE('sync')
        log = []
        run([a, b], steps=100, log=log)
        sent += sum(1 for _, _, m in log if m.startswith('W|'))
    unlearned = ['Enchant Bracer - Minor Stamina', 'Enchant Chest - Minor Mana', 'Enchant Cloak - Minor Agility',
                 'Lesser Magic Wand']
    ok = catalog(a) == unlearned and catalog(b) == [] and sent == 0
    check('Forever: unlearned recipes stay local, no trainer list on check-ins', ok,
          'Kota has %s, Krystal has %s, trainer-list messages %d' % (catalog(a), catalog(b), sent))


def test_unknown_sorted():
    # Trainer recipes sort by the skill they need, Forever's window recipes by where they turn gray, unknown last;
    # or A to Z when that's chosen.
    setup = r'''
      SPELL_NAMES[201]='Enchant Boots - Minor Speed'; SPELL_NAMES[202]='Enchant Bracer - Minor Health'
      SPELL_NAMES[203]='Enchant Chest - Minor Mana'; SPELL_NAMES[204]='Lesser Magic Wand'; SPELL_NAMES[205]='Enchant Cloak - Minor Agility'
      GuildForgeDB={schema=4,recipeInfo={Enchanting={
        ['201']={link='e201',reagents={},remote=true,source='Trainer',req=225},
        ['202']={link='e202',reagents={},remote=true,source='Trainer',req=1},
        ['203']={link='e203',reagents={},remote=true,source='Not learned',gray=60},
        ['204']={link='i5555',reagents={},remote=true,source='Not learned'},
        ['205']={link='e205',reagents={},remote=true,source='Not learned',gray=110}}}}'''
    a = Player('Arcbinky', ['First Aid', 9, 75], ['Linen Bandage'], setup=setup)
    a.fire('PLAYER_LOGIN')
    d = a.lua.globals().GF_TEST_unknown('Enchanting')
    order = [d[i] for i in range(1, len(d) + 1)]
    expected = ['Enchant Bracer - Minor Health', 'Enchant Chest - Minor Mana', 'Enchant Cloak - Minor Agility',
                'Enchant Boots - Minor Speed', 'Lesser Magic Wand']
    check('Not known in guild is sorted by profession skill', order == expected, str(order))
    a.lua.execute('GuildForgeDB.ui.sortAZ=true')
    d = a.lua.globals().GF_TEST_unknown('Enchanting')
    order = [d[i] for i in range(1, len(d) + 1)]
    check('Not known in guild sorts A to Z when chosen', order == sorted(expected), str(order))


def test_message_log():
    roster = "ROSTER={{'Kota Arkbinky',true},{'Bob Smith',true}}"
    realm = 'CAMWOW US2 Realm 1 PvE'
    a = Player('Kota', ['First Aid', 9, 75], ['Linen Bandage'], realm, setup=roster, surname='Arkbinky')
    b = Player('Bob', ['Tailoring', 24, 75], ['Bolt of Linen Cloth'], realm, setup=roster, surname='Smith')
    for p in (a, b):
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
    g = a.lua.globals()
    g.SlashCmdList.GUILDFORGE('log')
    run([a, b], steps=60)
    window = g.GuildForgeLogWindow
    window.__scripts.OnUpdate(window, 1)
    live = a.lua.eval('GF_NS.logWindow.text') or ''
    report = a.lua.eval('GF_NS.logText(GF_NS.logReport())')
    ok = (window.__shown and 'got from Bob-Smith: S¦Bob Smith¦' in live and 'sent V¦Kota Arkbinky¦' in live
          and '|' not in live and report.startswith('GuildForge v') and 'you: Kota Arkbinky' in report)
    check('message log window shows live messages and a copyable report', ok, live[:300])


def load_bot():
    import importlib.util
    spec = importlib.util.spec_from_file_location('guildforge_discord', os.path.join(HERE, '..', 'companion', 'guildforge_discord.py'))
    bot = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(bot)
    return bot


def bot_view(player):
    """The Discord bot's view of a player's saved data, written as at logout."""
    import tempfile
    bot = load_bot()
    player.fire('PLAYER_LOGOUT')
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, 'GuildForge.lua')
        text = player.lua.globals().GF_TEST_saved()
        with open(path, 'w', encoding='utf-8') as f:
            f.write(text)
        bucket, members = next(iter(bot.merge_members([path]).items()))
        extras = bot.merge_extras([path])[bucket]
        names = bot.merge_names([path])
    # The test clock runs in 2025; the bot's three-day cutoff uses the real one.
    bot.time.time = lambda: player.lua.globals().CLOCK
    return bot, bot.GuildData(bucket, members, 0, extras['news'], extras['requests'], names), text


def test_discord_bot():
    # The companion reads what GuildForge saved and builds the leaderboard and answers from it.
    roster = "ROSTER={{'Kota Arkbinky',true},{'Krystal Clear',true},{'Bob Smith',true}}"
    realm = 'CAMWOW US2 Realm 1 PvE'
    a = Player('Kota', ['Tailoring', 40, 75], ['Bolt of Linen Cloth'], realm, setup=roster, surname='Arkbinky')
    b = Player('Krystal', ['Tailoring', 70, 75], ['Bolt of Linen Cloth', 'Brown Linen Shirt', 'Linen Bag'], realm,
               setup=roster, surname='Clear')
    c = Player('Bob', ['Cooking', 55, 75], ['Spiced Wolf Meat'], realm, setup=roster, surname='Smith')
    for p in (a, b, c):
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
    run([a, b, c])
    bot, guild, text = bot_view(a)
    board = bot.build_leaderboard(guild)
    tailoring = dict((name, value) for name, value, _ in board['fields'])
    levels = bot.build_levels(guild, 'krystal')
    crafts = bot.build_crafts(guild, 'Krystal Clear', search='linen b')
    ok = (guild.name == 'Hidden Leaf' and list(tailoring) == ['Tailoring (2)', 'Cooking (1)']
          and tailoring['Tailoring (2)'].startswith('🥇 **Krystal Clear** 70/75 · 3 recipes')
          and '🥈 **Kota Arkbinky** 40/75' in tailoring['Tailoring (2)']
          and levels['title'] == "Krystal Clear's professions" and 'Tailoring** 70/75' in levels['description']
          and crafts['fields'] == [('Tailoring (1)', '• Linen Bag', False)]
          and bot.build_crafts(guild, 'Nobody')['title'] == 'Character not found')
    check('Discord bot: leaderboard, /levels and /crafts from saved data', ok,
          '%s | %s | %s' % (board['fields'], levels, crafts))
    db_part, names_part = text.split('\nGuildForgeNames = ')
    check('saved data: GuildForgeDB holds recipe IDs only; names are in GuildForgeNames for the bot',
          'Linen' not in db_part and 'Spiced Wolf Meat' not in db_part and '"Linen Bag"' in names_part
          and '"Spiced Wolf Meat"' in names_part, names_part[:300])


def test_forever_cooldowns():
    roster = "ROSTER={{'Kota Arkbinky',true},{'Frosty Ember',true}}"
    realm = 'CAMWOW US2 Realm 1 PvE'
    a = Player('Kota', ['Enchanting', 5, 75], [], realm, setup=roster + MODERN_PROFESSIONS + ' LOADED=true',
               surname='Arkbinky')
    b = Player('Frosty', ['Tailoring', 10, 75], ['Bolt of Linen Cloth'], realm, setup=roster, surname='Ember')
    for p in (a, b):
        p.fire('PLAYER_LOGIN')
    a.fire('TRADE_SKILL_SHOW')
    run([a, b])
    blips = b.view('Kota Arkbinky')[2]
    a.lua.globals().REAL_CD = 86400
    a.fire('TRADE_SKILL_SHOW')
    run([a, b])
    real = b.view('Kota Arkbinky')[2]
    check('Forever: the global cooldown is not a recipe cooldown; real ones still share', blips == '' and
          real == 'Runed Copper Rod', 'blips=%r real=%r' % (blips, real))


def test_transmute_longest():
    alch = r"""
      function IsPlayerSpell(id) return id==17187 or id==11479 or id==17559 or id==17560 or id==17561 or id==18560 end
      function GetSpellCooldown(id)
        if id==17187 then return GetTime(),48*3600 end
        -- Mooncloth cast before the computer last booted: the start reads 2^32 ms in the future.
        if id==18560 then return GetTime()+2^32/1000-3600,4*86400 end
        return 0,0
      end
    """
    cds = """(function() local out={} for _,c in ipairs((GF_NS.gatherCooldowns(nil,''))) do
      out[#out+1]=c.name..'='..(c.ready and 'ready' or math.floor((c.readyAt-time())/3600)..'h') end
      table.sort(out) return table.concat(out,',') end)()"""
    # Classic Era: every transmute writes the one transmute timer; one that reads ready must not hide
    # Arcanite's 48 hours, in the spell check or in the profession window.
    c = Player('Kota', ['Alchemy', 300, 300], [], setup=alch)
    c.fire('PLAYER_LOGIN')
    run([c])
    classic = c.lua.eval(cds)
    c.lua.execute("GF_NS.noteRecipeCooldown('Alchemy','17187',48*3600); GF_NS.noteRecipeCooldown('Alchemy','11479',nil); GF_NS.noteRecipeCooldown('Alchemy','17559',0)")
    c.lua.execute("GF_NS.noteRecipeCooldown('Alchemy','17187',0)")
    classic_window = c.lua.eval(cds)
    check('cooldowns: transmutes share a timer and the longest counts; Mooncloth reads past the 49.7-day wrap',
          classic == '18560=94h,t=47h' and classic_window in ('18560=94h,t=47h', '18560=94h,t=48h'),
          'classic=%r window=%r' % (classic, classic_window))
    # Forever shares the timer the same way, and guildmates see it.
    roster = "ROSTER={{'Kota Arkbinky',true},{'Frosty Ember',true}}"
    realm = 'CAMWOW US2 Realm 1 PvE'
    a = Player('Kota', ['Alchemy', 300, 300], [], realm, setup=roster + alch, surname='Arkbinky')
    b = Player('Frosty', ['Tailoring', 10, 75], ['Bolt of Linen Cloth'], realm, setup=roster, surname='Ember')
    for p in (a, b):
        p.fire('PLAYER_LOGIN')
    run([a, b])
    mine, theirs = a.lua.eval(cds), b.lua.eval(cds)
    a.lua.execute("GF_NS.noteRecipeCooldown('Alchemy','11479',0)")
    after = a.lua.eval(cds)
    check('Forever: the shared transmute timer reaches guildmates, and a ready reading cannot end it early',
          mine == '18560=94h,t=47h' and theirs == mine and after == mine,
          'mine=%r theirs=%r after=%r' % (mine, theirs, after))

GUILD_BANK = r'''
  -- GuildHold's API, stubbed: stock per item id, and every Request and callback recorded.
  BANK={has=true,stock={[2589]=120},calls={},callbacks=0}
  GuildBankToonsAPI={version=1,
    HasBank=function() return BANK.has end,
    Available=function(id) return BANK.stock[id] or 0,{} end,
    Request=function(items,note,mailTo)
      local copy={} for k,v in pairs(items) do copy[k]=v end
      BANK.calls[#BANK.calls+1]={items=copy,note=note,mailTo=mailTo}
      return {'req'..#BANK.calls},{},nil
    end,
    RegisterCallback=function(fn) BANK.callbacks=BANK.callbacks+1; BANK.fire=fn end}
'''
BANK_HELPERS = r'''
  BAGS={[2589]=3}
  function GetItemCount(id,bank) return (BAGS[id] or 0)+(bank and PERSONAL or 0) end
  WHISPERS={}
  C_ChatInfo.SendChatMessage=function(m,_,_,to) WHISPERS[#WHISPERS+1]={m=m,to=to} end
  TIPS={}
  GameTooltip.AddLine=function(_,text) TIPS[#TIPS+1]=text end
  function GF_TEST_tab(name)
    if not (GuildForgeWindow and GuildForgeWindow.__shown) then SlashCmdList.GUILDFORGE('') end
    for _,f in ipairs(frames) do
      if f.__kind=='CheckButton' and rawget(f,'name')==name then f.__scripts.OnClick(f) end
    end
  end
  function GF_TEST_expand(recipe)
    for _,f in ipairs(frames) do
      local label=rawget(f,'name')
      if f.__shown and rawget(f,'crafters') and type(label)=='table' and tostring(label.__text):find(recipe,1,true) then f.__scripts.OnClick(f) end
    end
  end
  -- What the window shows: reagent count lines, and buttons by label.
  function GF_TEST_view()
    local counts,buttons={},{}
    for _,f in ipairs(frames) do
      if f.__shown then
        local c=rawget(f,'count')
        if type(c)=='table' then counts[#counts+1]=c.__text end
        for _,k in ipairs({'b1','b2','b3'}) do
          local b=rawget(f,k)
          if b and b.__shown then buttons[b.__text]=b end
        end
      end
    end
    return table.concat(counts,' / '),buttons
  end
  -- Clicks the window's checkbox whose tooltip mentions text, as if it were ticked.
  function GF_TEST_checkbox(text)
    for _,f in ipairs(frames) do
      if f.__kind=='CheckButton' and not rawget(f,'name') and f.__scripts.OnEnter then
        local before=#TIPS
        f.__scripts.OnEnter(f)
        local tip=TIPS[before+1]
        if tip and tip:find(text,1,true) then f.GetChecked=function() return true end; f.__scripts.OnClick(f); return true end
      end
    end
    return false
  end
'''


def bank_player(setup=''):
    roster = "ROSTER={{'Kota Arkbinky',true},{'Bob Smith',true}}"
    realm = 'CAMWOW US2 Realm 1 PvE'
    a = Player('Kota', ['First Aid', 9, 75], ['Linen Bandage'], realm, setup=roster + setup + BANK_HELPERS, surname='Arkbinky')
    b = Player('Bob', ['Tailoring', 24, 75], ['Bolt of Linen Cloth'], realm, setup=roster, surname='Smith')
    for p in (a, b):
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
    run([a, b])
    a.fire('GUILD_ROSTER_UPDATE')  # Bob shows as online, so he's the crafter to ask
    g = a.lua.globals()
    g.GF_TEST_tab('Tailoring')
    g.GF_TEST_expand('Bolt of Linen Cloth')
    return a, g


def test_filtered_scan_warns_once():
    # A filtered profession window keeps the saved list; crafting rescans it each time, but chat hears it once.
    a = Player('Kota', ['Tailoring', 60, 75], ['Bolt of Linen Cloth', 'Linen Cloak', 'Brown Linen Vest'], setup=PRINTS)
    a.fire('PLAYER_LOGIN')
    a.fire('TRADE_SKILL_SHOW')
    for _ in range(5):
        a.step()
    g = a.lua.globals()
    g.TS_RECIPES = a.lua.table('Bolt of Linen Cloth')
    for _ in range(4):  # four crafts
        a.fire('TRADE_SKILL_UPDATE')
        for _ in range(5):
            a.step()
    said = a.printed('saved recipes')
    saved = g.GF_TEST_members()['Kota'].recipes
    check('filtered window: warned in chat once, saved list kept', len(said) == 1 and '1 of your 3' in said[0] and saved == 3,
          '%d messages, %d saved: %s' % (len(said), saved, said))


def test_update_notice():
    # An older version hears about a newer one once per session; the newer one, and dev builds, hear nothing.
    roster = "ROSTER={{'Arcbinky',true},{'Fortbek',true},{'Zed',true}};" + PRINTS
    old = Player('Arcbinky', ['Tailoring', 50, 75], ['Bolt of Linen Cloth'], setup=roster + "ADDON_VERSION='1.4.0'")
    new = Player('Fortbek', ['Mining', 50, 75], [], setup=roster + "ADDON_VERSION='v1.4.1'")
    dev = Player('Zed', ['Mining', 5, 75], [], setup=roster)
    players = (old, new, dev)
    for p in players:
        p.fire('PLAYER_LOGIN')
    for _ in range(3):
        for p in players:
            p.lua.globals().SlashCmdList.GUILDFORGE('sync')
        run(list(players), steps=120)
    notices = [p.printed(' is out (') for p in players]
    ok = len(notices[0]) == 1 and '1.4.1' in notices[0][0] and not notices[1] and not notices[2] \
        and old.lua.eval('GF_NS.newestVersion') == '1.4.1'
    check('update notice: once, only for older versions', ok, str(notices))


def test_older_versions(old):
    # 1.3.x can't read 1.4.0's messages: it hears that 1.4.0 is out, and the two don't mix data. 1.4.0 shows it
    # online with its version. 1.4.0 clients don't answer each other's notices on the old channel.
    roster = "ROSTER={{'Kota',true},{'Bob',true},{'Zed',true}};" + PRINTS
    kota = Player('Kota', ['Tailoring', 50, 75], ['Bolt of Linen Cloth'], setup=roster + "ADDON_VERSION='1.4.0'")
    bob = Player('Bob', ['Cooking', 50, 75], ['Spiced Wolf Meat'], setup=roster + "ADDON_VERSION='1.4.0'")
    zed = Player('Zed', ['Tailoring', 60, 75], ['Linen Cloak'], setup=roster + "ADDON_VERSION='1.3.4'", source=old)
    players = [kota, bob, zed]
    for p in players:
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
    log = []
    run(players, steps=400, log=log)
    told = zed.printed('GuildForge 1.4.0 is out')
    mixed = 'Zed' in kota.members() or 'Kota' in zed.members() or 'Bob' in zed.members()
    synced = kota.members().get('Bob') == (1, 1) and bob.members().get('Kota') == (1, 1)
    seen = kota.lua.eval("GF_NS.versionLabel('zed-livingflame')")
    legacy = [m for who, prefix, m in log if prefix == 'GFORGE' and who in ('Kota', 'Bob')]
    ok = len(told) == 1 and not mixed and synced and seen == 'v1.3.4' and len(legacy) <= 4
    check('older versions: told 1.4.0 is out, no data mixed, shown with their version, no notice ping-pong', ok,
          'told=%s mixed=%s synced=%s seen=%r legacy=%s' % (told, mixed, synced, seen, legacy))


def test_tab_clears_search():
    # A search left over from one tab would turn Home and All into search results.
    a, g = bank_player()
    box = a.lua.execute("for _,f in ipairs(frames) do if f.__kind=='EditBox' and f.__scripts.OnTextChanged then return f end end")
    box.SetText(box, 'bag')
    g.GF_TEST_tab('Home')
    check('tabs: switching tabs clears the search box', box.GetText(box) == '', repr(box.GetText(box)))


def test_guild_bank_hidden():
    # No GuildHold, or no bank in this guild: nothing bank-related shows.
    for label, setup in [('addon missing', ''), ('HasBank() false', GUILD_BANK + ' BANK.has=false')]:
        a, g = bank_player(setup)
        counts, buttons = g.GF_TEST_view()
        hidden = 'Guild bank' not in counts and 'Get mats from guild bank' not in buttons \
            and 'Craft order via guild bank' not in buttons and a.lua.eval('GF_NS.bankAPI()') is None
        check('guild bank: hidden when ' + label, hidden and '3 / 1' in counts and 'Ask Bob Smith' in buttons,
              '%s | %s' % (counts, list(buttons)))
    # The bank appearing later (a bank toon added) shows it through the callback, without a reload.
    g.BANK.has = True
    g.BANK.fire()
    a.step()
    counts, buttons = g.GF_TEST_view()
    check('guild bank: appears when the bank callback fires', 'Guild bank: 120' in counts
          and 'Get mats from guild bank' in buttons and g.BANK.callbacks == 1, '%s | %s' % (counts, list(buttons)))


def test_guild_bank_requests():
    a, g = bank_player(GUILD_BANK)
    counts, buttons = g.GF_TEST_view()
    check('guild bank: stock shown on reagent lines', 'Guild bank: 120' in counts, counts)
    # Ten on the shopping list: 10 Linen Cloth needed, 3 in bags, so ask for 7.
    a.lua.execute("GuildForgeDB.shopping['Tailoring|'..MOCK_SPELL('Bolt of Linen Cloth')]=10")
    g.GF_TEST_tab('Tailoring')
    _, buttons = g.GF_TEST_view()
    get = buttons['Get mats from guild bank']
    get.__scripts.OnClick(get)
    call = g.BANK.calls[1]
    check('guild bank: asks for what bags are missing', call is not None and dict(call['items'].items()) == {2589: 7}
          and call.note == 'for 10× Bolt of Linen Cloth' and call.mailTo is None,
          call and '%s %r %r' % (dict(call['items'].items()), call.note, call.mailTo))
    # Craft order: the same mats, mailed to the crafter GuildForge would whisper, who still gets the whisper.
    _, buttons = g.GF_TEST_view()
    order = buttons['Craft order via guild bank']
    order.__scripts.OnClick(order)
    call, whisper = g.BANK.calls[2], g.WHISPERS[1]
    check('guild bank: craft order goes to the crafter, who is whispered', call is not None and call.mailTo == 'Bob Smith'
          and dict(call['items'].items()) == {2589: 7} and whisper is not None and whisper.to == 'Bob Smith'
          and 'guild bank' in whisper.m, call and '%r %r' % (call.mailTo, whisper and whisper.m))
    # Shopping List: one button for every missing material.
    g.GF_TEST_tab('Shopping')
    _, buttons = g.GF_TEST_view()
    shop = buttons['Get mats from guild bank']
    if shop:
        shop.__scripts.OnClick(shop)
    call = g.BANK.calls[3]
    check('guild bank: Shopping List asks for all missing mats', call is not None and dict(call['items'].items()) == {2589: 7}
          and 'Bolt of Linen Cloth' in call.note, call and '%s %r' % (dict(call['items'].items()), call.note))
    # The bank has none: greyed out with the reason in its tooltip, and clicking does nothing.
    a.lua.execute('BANK.stock={}')
    g.GF_TEST_tab('Shopping')
    _, buttons = g.GF_TEST_view()
    shop = buttons['Get mats from guild bank']
    shop.__scripts.OnEnter(shop)
    shop.__scripts.OnClick(shop)
    tips = [g.TIPS[i] for i in range(1, len(g.TIPS) + 1)]
    check('guild bank: greyed out when the bank has none', not shop.IsEnabled(shop)
          and 'The guild bank has none of these right now' in tips and g.BANK.calls[4] is None, str(tips))
    # Your own recipe: no craft order.
    g.GF_TEST_tab('First Aid')
    g.GF_TEST_expand('Linen Bandage')
    _, buttons = g.GF_TEST_view()
    check('guild bank: no craft order for a recipe you know', 'Get mats from guild bank' in buttons
          and 'Craft order via guild bank' not in buttons, str(list(buttons)))
    a.lua.execute('''
      local gf=GF_NS
      gf.switchList(2)
      assert(not next(GuildForgeDB.shopping))
      GuildForgeDB.shopping['Tailoring|'..MOCK_SPELL('Bolt of Linen Cloth')]=6
      gf.clearList()
      gf.switchList(1)
      gf.initDB()
      assert(gf.supplyPlan().ask[2589]==7)
      PERSONAL=4
      GuildForgeDB.usePersonalBank=true
      local plan=gf.supplyPlan()
      assert(plan.bank==4 and plan.ask[2589]==3 and plan.packed==3)
      GuildForgeDB.usePersonalBank=false
      assert(not gf.samePlan(plan,gf.supplyPlan()))
      gf.switchList(2)
      gf.restoreList()
      assert(gf.supplyPlan().ask[2589]==3)
      gf.switchList(1)
    ''')
    check('three shopping lists preserve quantities and undo stays with its list', g.GuildForgeDB.shoppingSlot == 1)


NEWS_HELPERS = r"""
  -- Board and news as plain strings, and the text of the rows the window shows.
  function GF_TEST_board()
    local out={}
    for _,r in ipairs(GF_NS.allRequests()) do out[#out+1]=r.who..'|'..GF_NS.requestName(r)..'|'..r.qty..'|'..(r.takenBy or '')..'|'..(r.note or '') end
    return table.concat(out,';')
  end
  function GF_TEST_news()
    local out={}
    for _,e in ipairs(GF_NS.newsList()) do
      local what=e.r and GF_NS.recipeName(e.prof,e.r) or tostring(e.value or '')
      out[#out+1]=e.who..' '..e.kind..' '..(e.prof or '')..' '..what..(e.first and ' first' or '')..(e.other and (' for '..e.other) or '')
    end
    return table.concat(out,';')
  end
  function GF_TEST_rows()
    local out={}
    for _,f in ipairs(frames) do
      local text,when=rawget(f,'text'),rawget(f,'when')
      if f.__shown and type(when)=='table' and type(text)=='table' then out[#out+1]=tostring(text.__text) end
    end
    return table.concat(out,' / ')
  end
"""


def guild_of(names, setup=''):
    """Forever guildmates (first name, surname, skill, recipes), all logged in and synced."""
    roster = 'ROSTER={' + ','.join("{'%s %s',true}" % (n[0], n[1]) for n in names) + '}'
    realm = 'CAMWOW US2 Realm 1 PvE'
    players = []
    for first, surname, skill, recipes in names:
        p = Player(first, skill, recipes, realm, setup=roster + BANK_HELPERS + NEWS_HELPERS + setup, surname=surname)
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
        players.append(p)
    run(players)
    for p in players:
        p.fire('GUILD_ROSTER_UPDATE')
    return players


BOP_ITEMS = r"""
  -- Linen Cloak binds when it's made; other items bind when equipped (GetItemInfo's 14th value).
  BOP={['Linen Cloak']=true}
  local baseInfo=GetItemInfo
  function GetItemInfo(id)
    local n=baseInfo(id)
    if not n then return nil end
    return n,nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,BOP[n] and 1 or 2
  end
"""


def test_bind_on_pickup():
    kota, bob = guild_of([('Kota', 'Arkbinky', ['First Aid', 9, 75], ['Linen Bandage']),
                          ('Bob', 'Smith', ['Tailoring', 24, 75], ['Bolt of Linen Cloth', 'Linen Cloak'])], setup=BOP_ITEMS)
    lists = kota.lua.eval("""(function() local d=GF_NS.professionData('Tailoring','')
      local a,b={},{} for _,r in ipairs(d.fr) do a[#a+1]=r.name end for _,r in ipairs(d.bop) do b[#b+1]=r.name end
      return table.concat(a,',')..'|'..table.concat(b,',') end)()""")
    check('bind on pickup: in its own list, not the main one', lists == 'Bolt of Linen Cloth|Linen Cloak', lists)
    tok = kota.lua.eval("GF_NS.professionData('Tailoring','').bop[1].key")
    posted = kota.lua.eval("GF_NS.postRequest('Tailoring','%s',1)" % tok)
    others = bob.lua.eval("tostring(GF_NS.canMakeRequest({prof='Tailoring',tok='%s'}))" % tok)
    check('bind on pickup: no requests, and nobody can take one for you', posted is None and others == 'false', '%r %r' % (posted, others))
    # Expanded in its section: no Ask or Request, and the reason instead.
    k = kota.lua.globals()
    k.GF_TEST_tab('Tailoring')
    opened = kota.lua.eval("""(function() for _,f in ipairs(frames) do local l=rawget(f,'label')
      if f.__shown and type(l)=='table' and l.__text=='Bind on pickup (crafter only)' then f.__scripts.OnClick(f) return true end end
      return false end)()""")
    k.GF_TEST_expand('Linen Cloak')
    _, buttons = k.GF_TEST_view()
    check('bind on pickup: expanded, it offers no request or crafter to ask', opened and 'Bind on pickup' in buttons
          and 'Request' not in buttons and not any(str(t).startswith('Ask ') for t in buttons), str(list(buttons)))

def test_guild_news():
    kota, bob = guild_of([('Kota', 'Arkbinky', ['First Aid', 9, 75], ['Linen Bandage']),
                          ('Bob', 'Smith', ['Tailoring', 24, 75], ['Bolt of Linen Cloth'])])
    check('news: nothing on first sync (catching up is not news)', kota.lua.globals().GF_TEST_news() == '',
          kota.lua.globals().GF_TEST_news())
    # Bob levels to 51 and learns a recipe nobody else has.
    g = bob.lua.globals()
    g.SKILL = bob.lua.table('Tailoring', 51, 75)
    g.TS_RECIPES = bob.lua.table('Bolt of Linen Cloth', 'Brown Linen Shirt')
    bob.fire('SKILL_LINES_CHANGED')
    bob.fire('TRADE_SKILL_SHOW')
    run([kota, bob])
    seen, own = kota.lua.globals().GF_TEST_news(), g.GF_TEST_news()
    expected = ['Bob Smith skill Tailoring 50', 'Bob Smith learned Tailoring Brown Linen Shirt first']
    check('news: a guildmate\'s skill milestone and first-in-guild recipe', all(e in seen for e in expected), seen)
    check('news: your own milestones too', all(e in own for e in expected), own)
    # Another few points within hours replace the milestone instead of adding lines.
    g.SKILL = bob.lua.table('Tailoring', 76, 150)
    bob.fire('SKILL_LINES_CHANGED')
    run([kota, bob])
    seen = kota.lua.globals().GF_TEST_news()
    check('news: a leveling spree stays one line', seen.count('skill Tailoring') == 1 and 'skill Tailoring 75' in seen, seen)
    bot, guild, _ = bot_view(kota)
    lines = [bot.news_line(e, guild.names) for e in guild.news]
    check('Discord bot: guild news lines', '📈 **Bob Smith** reached **75** Tailoring' in lines
          and '📜 **Bob Smith** learned **Brown Linen Shirt** (Tailoring) ⭐ *first in the guild*' in lines, str(lines))
    k = kota.lua.globals()
    k.GF_TEST_tab('Home')
    rows = k.GF_TEST_rows()
    check('Home tab: guild news and who is online', 'reached' in rows and 'Brown Linen Shirt' in rows
          and 'first in the guild' in rows and 'Bob Smith' in rows and 'Tailoring' in rows, rows)


def test_profession_named_differently():
    # Ana's skill list words Cooking differently from its window (seen on a Spanish client), so it wasn't found
    # and guildmates saw her Cooking as 0 / 0. Opening the window learns the name.
    differs = r"""
      function GetLocale() return 'esES' end
      function GetNumSkillLines() return 3 end
      function GetSkillLineInfo(i)
        if i==1 then return 'Professions',true end
        if i==2 then return 'Tailoring',false,nil,50,nil,nil,75 end
        return 'Arte culinario',false,nil,SKILL[2],nil,nil,SKILL[3]
      end
      function GetTradeSkillLine() return SKILL[1],SKILL[2],SKILL[3] end
    """
    roster = "ROSTER={{'Ana Zar',true},{'Bob Smith',true}};"
    ana = Player('Ana', ['Cooking', 40, 75], ['Spiced Wolf Meat'], 'CAMWOW US2 Realm 1 PvE',
                 setup=roster + NEWS_HELPERS + differs, surname='Zar')
    bob = Player('Bob', ['Tailoring', 24, 75], ['Bolt of Linen Cloth'], 'CAMWOW US2 Realm 1 PvE',
                 setup=roster + NEWS_HELPERS, surname='Smith')
    for p in (ana, bob):
        p.fire('PLAYER_LOGIN')
    run([ana, bob])
    before = bob.lua.execute(GF_SKILL_OF % 'Ana')
    ana.fire('TRADE_SKILL_SHOW')
    run([ana, bob])
    learned = ana.lua.eval("((GuildForgeDB.professionNames or {}).esES or {})['Arte culinario']")
    seen = bob.lua.execute(GF_SKILL_OF % 'Ana')
    check('profession named differently: the window teaches the name, kept per language', learned == 'Cooking', str(learned))
    check('profession named differently: guildmates see the real skill, not 0 / 0',
          before == '' and seen == '40/75', 'before %r, after %r' % (before, seen))
    news = ana.lua.globals().GF_TEST_news()
    check('profession named differently: not news that you took it up', 'took' not in news, news)

    # Maxed Cooking (300/300) matches a language skill too, so the name can't be learned: share the window's skill.
    lines = r"""
      function GetLocale() return 'esES' end
      LINES={{'Profesiones',true,true},{'Arte culinario',false,nil,300,nil,nil,300},
             {'Idiomas',true,true},{'Lengua: común',false,nil,300,nil,nil,300}}
      function GetNumSkillLines() return #LINES end
      function GetSkillLineInfo(i) return unpack(LINES[i]) end
      function GetTradeSkillLine() return SKILL[1],SKILL[2],SKILL[3] end
    """
    roster = "ROSTER={{'Cara Zar',true},{'Bob Smith',true}};"
    cara = Player('Cara', ['Cooking', 300, 300], ['Spiced Wolf Meat'], 'CAMWOW US2 Realm 1 PvE',
                  setup=roster + NEWS_HELPERS + lines, surname='Zar')
    bob2 = Player('Bob', ['Tailoring', 24, 75], ['Bolt of Linen Cloth'], 'CAMWOW US2 Realm 1 PvE',
                  setup=roster + NEWS_HELPERS, surname='Smith')
    for p in (cara, bob2):
        p.fire('PLAYER_LOGIN')
    run([cara, bob2])
    cara.fire('TRADE_SKILL_SHOW')
    run([cara, bob2])
    saved = """(function() for _,t in pairs(GuildForgeDB.windowSkills or {}) do
      if t.Cooking then return t.Cooking.rank..'/'..t.Cooking.max end end return '' end)()"""
    seen, kept = bob2.lua.execute(GF_SKILL_OF % 'Cara'), cara.lua.eval(saved)
    check('profession named differently: maxed and tied with a language, guildmates still see the skill',
          seen == '300/300' and kept == '300/300', 'seen %r, saved %r' % (seen, kept))
    news = cara.lua.globals().GF_TEST_news()
    check('profession named differently: tied, still not news that you took it up', 'took' not in news, news)
    # A new weapon skill, or a collapsed section, doesn't drop it.
    cara.lua.execute("LINES[#LINES+1]={'Espadas',false,nil,1,nil,nil,300}")
    cara.fire('SKILL_LINES_CHANGED')
    cara.lua.execute("LINES[3]={'Idiomas',true,false}; table.remove(LINES,4)")
    cara.fire('SKILL_LINES_CHANGED')
    cara.lua.execute("LINES[3]={'Idiomas',true,true}; table.insert(LINES,4,{'Lengua: común',false,nil,300,nil,nil,300})")
    cara.fire('SKILL_LINES_CHANGED')
    run([cara, bob2])
    kept = cara.lua.eval(saved)
    check('profession named differently: a new skill or a collapsed section keeps it', kept == '300/300', kept)
    # Unlearning it removes its line: no longer shared.
    cara.lua.execute("table.remove(LINES,2)")
    cara.fire('SKILL_LINES_CHANGED')
    run([cara, bob2])
    seen, kept = bob2.lua.execute(GF_SKILL_OF % 'Cara'), cara.lua.eval(saved)
    check('profession named differently: unlearned at max level, no longer shared',
          seen == '' and kept == '', 'seen %r, saved %r' % (seen, kept))


# A member's Cooking skill as "rank/max" (empty when none was shared).
GF_SKILL_OF = """local out=''
  for _,b in pairs(GuildForgeDB.guilds) do for who,r in pairs(b.members) do
    if who:find('%s') then for _,p in ipairs(r.professions or {}) do
      if p.name=='Cooking' then out=p.rank..'/'..p.max end end end end end
  return out"""


def test_request_board():
    kota, bob, cara = guild_of([('Kota', 'Arkbinky', ['First Aid', 9, 75], ['Linen Bandage']),
                                ('Bob', 'Smith', ['Tailoring', 24, 75], ['Bolt of Linen Cloth']),
                                ('Cara', 'Lee', ['Cooking', 10, 75], ['Spiced Wolf Meat'])])
    k, b, c = (p.lua.globals() for p in (kota, bob, cara))
    # The Request button on a recipe you don't know.
    k.GF_TEST_tab('Tailoring')
    k.GF_TEST_expand('Bolt of Linen Cloth')
    _, buttons = k.GF_TEST_view()
    check('requests: Request button on a recipe you can\'t make', 'Request' in buttons, str(list(buttons)))
    # The Request dialog: one by default, + makes it two, then a note and Post.
    req = buttons['Request']
    req.__scripts.OnClick(req)
    dialog = k.GuildForgeRequestDialog
    opened = dialog.__shown and dialog.qty.GetText(dialog.qty) == '1' and dialog.title.__text == 'Request Bolt of Linen Cloth'
    dialog.plus.__scripts.OnClick(dialog.plus)
    dialog.note.SetText(dialog.note, 'have the mats')
    dialog.post.__scripts.OnClick(dialog.post)
    check('requests: the dialog sets an amount and posts', opened and not dialog.__shown, dialog.qty.GetText(dialog.qty))
    run([kota, bob, cara])
    want = 'Kota Arkbinky|Bolt of Linen Cloth|2||have the mats'
    check('requests: a post reaches the guild', b.GF_TEST_board() == want and c.GF_TEST_board() == want
          and bob.lua.eval('GF_NS.requestsYouCanMake()') == 1 and cara.lua.eval('GF_NS.requestsYouCanMake()') == 0,
          '%s | %s' % (b.GF_TEST_board(), c.GF_TEST_board()))
    # Bob takes it from his Request Board: Kota is whispered and everyone sees it taken.
    b.GF_TEST_tab('Requests')
    _, buttons = b.GF_TEST_view()
    take = buttons["I'll make it"]
    take.__scripts.OnClick(take)
    run([kota, bob, cara])
    whisper = b.WHISPERS[1]
    taken = 'Kota Arkbinky|Bolt of Linen Cloth|2|Bob Smith|have the mats'
    check('requests: taking one whispers the poster and shows for everyone', whisper is not None and whisper.to == 'Kota Arkbinky'
          and 'Bolt of Linen Cloth' in whisper.m and k.GF_TEST_board() == taken and c.GF_TEST_board() == taken,
          '%s | %s | %s' % (whisper and whisper.m, k.GF_TEST_board(), c.GF_TEST_board()))
    # A guildmate who logs in later catches up from Kota's check-in.
    dave = Player('Dave', ['Mining', 30, 75], [], 'CAMWOW US2 Realm 1 PvE', surname='Jones', setup=(
        "ROSTER={{'Kota Arkbinky',true},{'Bob Smith',true},{'Cara Lee',true},{'Dave Jones',true}}" + BANK_HELPERS + NEWS_HELPERS))
    dave.fire('PLAYER_LOGIN')
    run([kota, bob, cara, dave])
    d = dave.lua.globals()
    check('requests: a late login catches up', d.GF_TEST_board() == taken, d.GF_TEST_board())
    bot, guild, _ = bot_view(dave)
    msg = bot.build_requests(guild)
    check('Discord bot: /requests', msg['fields'] and msg['fields'][0][0] == 'Tailoring (1)'
          and '2× **Bolt of Linen Cloth** for Kota Arkbinky' in msg['fields'][0][1] and 'Bob Smith is on it' in msg['fields'][0][1]
          and 'have the mats' in msg['fields'][0][1], str(msg))
    # Kota got it: done, off every board, and Bob gets the credit in guild news.
    kota.lua.eval("GF_NS.closeRequest(GF_NS.allRequests()[1].id,true)")
    run([kota, bob, cara, dave])
    check('requests: done takes it off every board', all(p.lua.globals().GF_TEST_board() == '' for p in (kota, bob, cara, dave)),
          ' | '.join(p.lua.globals().GF_TEST_board() for p in (kota, bob, cara, dave)))
    credit = 'Bob Smith filled Tailoring Bolt of Linen Cloth for Kota Arkbinky'
    check('requests: the crafter is credited in guild news', credit in k.GF_TEST_news() and credit in b.GF_TEST_news(),
          '%s | %s' % (k.GF_TEST_news(), b.GF_TEST_news()))
    # Cancelled while Dave was away: his next sync drops it.
    post = "GF_NS.postRequest('Tailoring',tostring(MOCK_SPELL('Bolt of Linen Cloth')),1)"
    kota.lua.eval(post)
    run([kota, bob, cara, dave])
    kota.lua.eval("GF_NS.closeRequest(GF_NS.allRequests()[1].id,false)")
    run([kota, bob, cara])
    stale = d.GF_TEST_board()
    d.SlashCmdList.GUILDFORGE('sync')
    run([kota, bob, cara, dave])
    check('requests: one cancelled while you were away is dropped on sync', stale != '' and d.GF_TEST_board() == '',
          '%r -> %r' % (stale, d.GF_TEST_board()))
    # Old requests close themselves after three days.
    kota.lua.eval(post)
    run([kota, bob])
    b.CLOCK = b.CLOCK + 3 * 86400 + 60
    check('requests: expire after three days', b.GF_TEST_board() == '', b.GF_TEST_board())


SPANISH = r"""
  SPELLS={[3908]='Sastrería',[2259]='Alquimia',[2018]='Herrería',[7411]='Encantamiento',[4036]='Ingeniería',
    [2108]='Peletería',[2575]='Minería',[8613]='Desuello',[2550]='Cocina',[3273]='Primeros auxilios',[7620]='Pesca',
    [18560]='Tela lunar',[17187]='Transmutar: arcanita'}
  -- The same recipes as on an English client (same IDs), named in Spanish here.
  TRANSLATE={['Rollo de paño de lino']='Bolt of Linen Cloth',['Capa de lino']='Linen Cloak'}
  local base=GetSpellInfo
  function GetSpellInfo(id) return SPELLS[id] or base(id) end
  function GetLocale() return 'esES' end
  -- Pablo knows Mooncloth, three days to go.
  function IsPlayerSpell(id) return id==18560 end
  function GetSpellCooldown(id) if id==18560 then return GetTime(),3*86400 end return 0,0 end
"""
ENGLISH = r"""
  SPELLS={[18560]='Mooncloth',[17187]='Transmute: Arcanite',[555555]='Linen Hood'}
  ITEM_NAMES[9999]='Linen Hood'
  local base=GetSpellInfo
  function GetSpellInfo(id) return SPELLS[id] or base(id) end
"""


def recipe_names(player, prof):
    return player.lua.execute("""local _,r=GF_NS.gather('%s'); local out={}
      for _,x in ipairs(r) do out[#out+1]=x.name end table.sort(out) return table.concat(out,',')""" % prof)


def test_spanish_client():
    roster = "ROSTER={{'Pablo',true},{'Bob',true}};"
    pablo = Player('Pablo', ['Sastrería', 50, 75], ['Capa de lino', 'Rollo de paño de lino'], setup=roster + SPANISH)
    bob = Player('Bob', ['Tailoring', 24, 75], ['Bolt of Linen Cloth'], setup=roster + ENGLISH)
    for p in (pablo, bob):
        p.fire('PLAYER_LOGIN')
    run([pablo, bob], steps=60)
    pablo.fire('TRADE_SKILL_SHOW')
    bob.fire('TRADE_SKILL_SHOW')
    run([pablo, bob])
    view = bob.view('Pablo')
    check('Spanish client: professions recognised and shared as Tailoring', view is not None and view[0] == 'Tailoring' and view[1] == 'Tailoring', str(view))
    names, pablo_names = recipe_names(bob, 'Tailoring'), recipe_names(pablo, 'Tailoring')
    check('languages: one recipe list, each guildmate reads it in their own language',
          names == 'Bolt of Linen Cloth,Linen Cloak' and pablo_names == 'Capa de lino,Rollo de paño de lino', '%s | %s' % (names, pablo_names))
    # Settled: further check-ins don't send the list or its reagents again.
    sent = 0
    for _ in range(3):
        bob.lua.globals().SlashCmdList.GUILDFORGE('sync')
        pablo.lua.globals().SlashCmdList.GUILDFORGE('sync')
        log = []
        run([pablo, bob], steps=150, log=log)
        sent += sum(1 for _, _, m in log if m[:2] in ('L|', 'M|', 'D|', 'N|'))
    check('Spanish client: no re-download loop between languages', sent == 0, '%d list messages' % sent)
    # Not known in guild: a trainer recipe (by item) a guildmate knows (by spell) isn't "unknown", one listed both
    # by its spell and its item shows once, and an item the game hasn't loaded yet shows without an error.
    bob.lua.execute("""local t=GuildForgeDB.recipeInfo.Tailoring
      local cloak='i'..MOCK_ITEM('Linen Cloak')
      t[cloak]={link=cloak,source='Trainer',remote=true,reagents={}}
      t['i9999']={link='i9999',source='Trainer',remote=true,reagents={}}
      t['555555']={link='i9999',source='Trainer',remote=true,reagents={}}
      t['i8888']={link='i8888',source='Trainer',remote=true,reagents={}}""")
    try:
        unknown = list(bob.lua.globals().GF_TEST_unknown('Tailoring').values())
    except Exception as e:  # noqa: BLE001
        unknown = [str(e).splitlines()[0]]
    check('languages: Not known in guild matches recipes by item and lists each once', unknown == ['Item 8888', 'Linen Hood'], str(unknown))
    # A request in English for a recipe Pablo knows in Spanish: he's told he can make it.
    bob.lua.eval("GF_NS.postRequest('Tailoring',tostring(MOCK_SPELL('Bolt of Linen Cloth')),2)")
    run([pablo, bob], steps=60)
    can = pablo.lua.eval('GF_NS.requestsYouCanMake()')
    shown = pablo.lua.eval('GF_NS.requestName(GF_NS.allRequests()[1])')
    check('languages: a request is recognised and shown in your language', can == 1 and shown == 'Rollo de paño de lino',
          '%s can make, shown as %r' % (can, shown))
    # Cooldowns go out by ID and show in each reader's language.
    pablo.lua.execute("GF_NS.doRefresh()")
    bob.lua.globals().SlashCmdList.GUILDFORGE('sync')
    run([pablo, bob], steps=80)
    keys = pablo.lua.execute("local out={} for _,b in pairs(GuildForgeDB.guilds) do for w,r in pairs(b.members) do for n in pairs(r.cooldowns or {}) do out[#out+1]=n end end end return table.concat(out,',')")
    bob_cds = bob.lua.execute("local out={} for _,cd in ipairs((GF_NS.gatherCooldowns(nil,''))) do out[#out+1]=GF_NS.cooldownLabel(cd.name) end return table.concat(out,',')")
    labels = pablo.lua.eval("GF_NS.cooldownLabel('18560')..'|'..GF_NS.cooldownLabel('t')")
    check('languages: cooldowns shared by ID, shown in your language',
          keys == '18560' and bob_cds == 'Mooncloth' and labels == 'Tela lunar|Transmutar', '%r | %r | %r' % (keys, bob_cds, labels))


def test_profession_names():
    # Profession names are shown in your language; saved data and guild messages keep the English key.
    roster = "ROSTER={{'Pablo',true},{'Bob',true}};"
    pablo = Player('Pablo', ['Sastrería', 50, 75], ['Capa de lino', 'Rollo de paño de lino'], setup=roster + SPANISH)
    bob = Player('Bob', ['Tailoring', 24, 75], ['Bolt of Linen Cloth'], setup=roster + ENGLISH)
    for p in (pablo, bob):
        p.fire('PLAYER_LOGIN')
    run([pablo, bob], steps=60)
    pablo.fire('TRADE_SKILL_SHOW')
    run([pablo, bob])
    labels = pablo.lua.execute("return GF_NS.professionLabel('Tailoring')..','..GF_NS.professionLabel('Herbalism')")
    check('profession names: shown in your language (Herbalism, with no spell, stays English)',
          labels == 'Sastrería,Herbalism', labels)
    english = bob.lua.execute("return GF_NS.professionLabel('Tailoring')")
    check('profession names: unchanged on an English client', english == 'Tailoring', english)
    view = bob.view('Pablo')
    check('profession names: still shared under the English key', view is not None and view[0] == 'Tailoring', str(view))
    shown = pablo.lua.execute("""local GF=GF_NS
      local who; for w in pairs(GuildForgeDB.guilds[next(GuildForgeDB.guilds)].members) do if w:find('Bob') then who=w end end
      local took=GF.newsText({who=who,kind='took',prof='Tailoring',t=time()})
      local d=GF.professionData('Tailoring','sastr')
      return took:gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r','')..' / '..#d.fc..' crafters found'""")
    check('profession names: news and search use your language (and GuildForge\'s own words are Spanish too)',
          shown.endswith('aprendió Sastrería / 2 crafters found'), shown)


def test_filters():
    # Online only hides offline crafters and recipes nobody online can make; A to Z reorders recipes.
    kota, bob = guild_of([('Kota', 'Arkbinky', ['Tailoring', 90, 150], ['Woolen Cape', 'Bolt of Linen Cloth']),
                          ('Bob', 'Smith', ['Tailoring', 120, 150], ['Azure Silk Hood', 'Bolt of Linen Cloth'])])
    k = kota.lua.globals()
    kota.lua.execute("ROSTER[2][2]=false")  # Bob logs off
    kota.fire('GUILD_ROSTER_UPDATE')

    def shown():
        return kota.lua.execute("""local d=GF_NS.professionData('Tailoring',''); local r,c={},{}
          for _,x in ipairs(d.fr) do r[#r+1]=x.name end for _,x in ipairs(d.fc) do c[#c+1]=x.character end
          return table.concat(r,',')..' / '..table.concat(c,',')""")
    everyone = shown()
    k.GF_TEST_tab('Tailoring')
    ticked = k.GF_TEST_checkbox('online')
    only = shown()
    kota.lua.execute('GuildForgeDB.ui.onlineOnly=nil; GuildForgeDB.ui.sortAZ=true')
    az = shown()
    ok = ticked and everyone.split(' / ')[1] == 'Kota Arkbinky,Bob Smith' \
        and only == 'Bolt of Linen Cloth,Woolen Cape / Kota Arkbinky' \
        and az.split(' / ')[0] == 'Azure Silk Hood,Bolt of Linen Cloth,Woolen Cape'
    check('filters: Online only and A to Z', ok, 'ticked=%s | %s | %s | %s' % (ticked, everyone, only, az))


LOCALES_DIR = os.path.join(HERE, '..', 'Locales')
HELP_WORDS = ('sync', 'push', 'settings', 'home', 'requests', 'clear', 'minimap', 'who', 'status', 'debug', 'log', 'welcome')


def used_phrases():
    # Every phrase GuildForge.lua looks up: the literal inside each T(...), plus the ones it picks at run time.
    found = set()
    for m in re.finditer(r"""\bT\((?:old and )?(?:info\.source or )?(?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")""", ADDON):
        found.add((m.group(1) if m.group(1) is not None else m.group(2)).replace("\\'", "'").replace('\\"', '"'))
    found.update(['Scanned {1} {2} recipes; sharing them with the guild.', 'Not learned'])
    return found


def test_translations():
    used = used_phrases()
    codes = sorted(f[:-4] for f in os.listdir(LOCALES_DIR) if re.match(r'^[a-z]{2}[A-Z]{2}\.lua$', f))
    toc = open(os.path.join(HERE, '..', 'GuildForge.toc'), encoding='utf-8').read()
    listed = all(('Locales\\%s.lua' % c) in toc for c in codes)
    same = all(open(os.path.join(HERE, '..', t), encoding='utf-8').read().count('Locales\\') == len(codes) + 1
               for t in ('GuildForge_Forever.toc', 'GuildForge_Vanilla.toc'))
    check('translations: every language file is in all three TOCs', listed and same, ', '.join(codes))
    for code in codes + ['esMX']:
        setup = "LOCALE='%s';" % code
        try:
            a, g = bank_player(setup)
        except Exception as e:
            check('translations %s: loads' % code, False, str(e)[:300])
            continue
        tr = {k: v for k, v in a.lua.globals().GF_NS.L.items()}
        stale = sorted(set(tr) - used)
        missing = sorted(used - set(tr))
        marks = [k for k, v in tr.items() if sorted(re.findall(r'\{\d\}', k)) != sorted(re.findall(r'\{\d\}', v))]
        bars = [k for k, v in tr.items() if '|' in v or not v.strip()]
        help_text = tr.get(next((k for k in used if k.startswith('/guildforge opens')), ''), '')
        lost = [w for w in HELP_WORDS if not re.search(r'(^|[^A-Za-z])%s([^A-Za-z]|$)' % w, help_text)]
        check('translations %s: every phrase translated, none left over' % code, not stale and not missing,
              'missing %s; not used %s' % (missing[:5], stale[:5]))
        check('translations %s: same {1} {2} slots as the English, no | codes' % code, not marks and not bars,
              '%s %s' % (marks[:3], bars[:3]))
        check('translations %s: /gf help keeps the command words' % code, not lost, str(lost))
        # Every screen and tooltip draws in this language without an error.
        errors = []
        def safely(label, fn):
            try:
                fn()
            except Exception as e:
                errors.append('%s: %s' % (label, str(e).splitlines()[0][:160]))
        for tab in ('Home', 'All', 'Requests', 'Shopping', 'Tailoring', 'First Aid'):
            safely('tab ' + tab, lambda: g.GF_TEST_tab(tab))
        g.GF_TEST_tab('Tailoring')  # bank_player expanded Bolt of Linen Cloth there; it stays open
        button = tr.get('Add to list', 'Add to list')
        shown = g.GF_TEST_view()[1][button] is not None
        hover = a.lua.eval("""function()
          local failed={}
          for _,f in ipairs(frames) do
            local fn=f.__shown~=false and f.__scripts.OnEnter
            if fn then local ok,e=pcall(fn,f); if not ok then failed[#failed+1]=tostring(e) end end
          end
          return table.concat(failed,' / ')
        end""")
        safely('tooltips', lambda: errors.append(hover()) if hover() else None)
        for cmd in ('settings', 'welcome', 'help', 'who', 'minimap', 'minimap', 'home', 'requests'):
            safely('/gf ' + cmd, lambda: g.SlashCmdList.GUILDFORGE(cmd))
        safely('request dialog', lambda: a.lua.execute("GF_NS.askRequest('Tailoring',GF_NS.encTok and next(GuildForgeDB.recipeInfo.Tailoring) or '1',2)"))
        safely('news', lambda: a.lua.execute("""for _,k in ipairs({'skill','took','learned','learnedMany','filled'}) do
            GF_NS.newsText({who='Bob Smith',kind=k,prof='Tailoring',value=3,r='1',first=true,other='Bob Smith'}) end"""))
        check('translations %s: every screen draws without an error, in this language' % code,
              not errors and shown and button != 'Add to list', '; '.join(errors)[:400] + ' | button %r shown=%s' % (button, shown))


def test_welcome():
    # The welcome tour shows once, a few seconds after the first login, and again from Settings or /gf welcome.
    click = """local label=...
      for _,f in ipairs(frames) do if f.__kind=='Button' and f.__text==label and f.__shown~=false then f.__scripts.OnClick(f); return true end end
      return false"""
    a = Player('Arcbinky', ['First Aid', 9, 75], [])
    a.fire('PLAYER_LOGIN')
    g = a.lua.globals()
    early = g.GuildForgeWelcome is not None
    run([a], steps=12)
    shown = g.GuildForgeWelcome is not None and g.GuildForgeWelcome.__shown and g.GuildForgeDB.settings.welcomeSeen
    opened = a.lua.eval('function(l) ' + click.replace('local label=...', 'local label=l') + ' end')('Open GuildForge')
    check('welcome: shown once a few seconds after the first login; Open GuildForge opens the window',
          not early and shown and opened and not g.GuildForgeWelcome.__shown and g.GuildForgeWindow.__shown,
          'early=%s shown=%s opened=%s' % (early, shown, opened))
    # Seen before: not shown again at login, but Settings and /gf welcome bring it back.
    b = Player('Fortbek', ['First Aid', 9, 75], [], setup="GuildForgeDB={schema=4,settings={welcomeSeen=true}}")
    b.fire('PLAYER_LOGIN')
    run([b], steps=12)
    h = b.lua.globals()
    quiet = h.GuildForgeWelcome is None
    h.SlashCmdList.GUILDFORGE('settings')
    from_settings = b.lua.eval('function(l) ' + click.replace('local label=...', 'local label=l') + ' end')('Show welcome')
    again = h.GuildForgeWelcome is not None and h.GuildForgeWelcome.__shown
    h.GuildForgeWelcome.Hide(h.GuildForgeWelcome)
    h.SlashCmdList.GUILDFORGE('welcome')
    check('welcome: not shown again at login once seen; Settings and /gf welcome show it',
          quiet and from_settings and again and h.GuildForgeWelcome.__shown, 'quiet=%s settings=%s again=%s' % (quiet, from_settings, again))
    # Upgrading to 1.4.0 keeps settings, and players who never saw the tour get it once.
    c = Player('Zed', ['First Aid', 9, 75], [], setup="GuildForgeDB={settings={scale=1}}")
    c.fire('PLAYER_LOGIN')
    run([c], steps=12)
    check('welcome: shown once to players upgrading from an older version', c.lua.globals().GuildForgeWelcome is not None
          and c.lua.globals().GuildForgeWelcome.__shown)


# A tailor with 60 recipes, for the message counts below.
ID_RECIPES = ['Tailored Item Number %02d of the Long Recipe List' % i for i in range(1, 62)]


def tailor_pair(source=None):
    roster = "ROSTER={{'Kota',true},{'Bob',true}};"
    kota = Player('Kota', ['Tailoring', 150, 225], ID_RECIPES[:60], setup=roster, source=source)
    bob = Player('Bob', ['Mining', 50, 75], [], setup=roster, source=source)
    for p in (kota, bob):
        p.fire('PLAYER_LOGIN')
    run([kota, bob], steps=40)
    kota.fire('TRADE_SKILL_SHOW')
    return kota, bob


def tailor_guild(source=None):
    """Three tailors with overlapping 40-recipe lists share them; then a guildmate logs in. Messages per phase."""
    names = ['Kota', 'Bob', 'Cara', 'Dave']
    roster = 'ROSTER={' + ','.join("{'%s',true}" % n for n in names) + '}'
    players = []
    for n, recipes in zip(names, [ID_RECIPES[0:40], ID_RECIPES[20:60], ID_RECIPES[10:50]]):
        p = Player(n, ['Tailoring', 150, 225], recipes, setup=roster, source=source)
        p.fire('PLAYER_LOGIN')
        p.fire('TRADE_SKILL_SHOW')
        players.append(p)
    sharing = run(players, steps=400)
    dave = Player('Dave', ['Mining', 50, 75], [], setup=roster, source=source)
    dave.fire('PLAYER_LOGIN')
    late = run(players + [dave], steps=400)
    return sharing, late, dave


def test_efficiency(old):
    # The same lists from 1.3.4 and from 1.4.0: reagents go out once per guild, not once per crafter.
    sharing, late, dave = tailor_guild()
    got = dave.members()
    complete = all(got.get(n) == (1, 40) for n in ('Kota', 'Bob', 'Cara')) and details_got(dave, 'Tailoring') == 60
    if old:
        old_sharing, old_late, _ = tailor_guild(old)
        check('1.4.0: three tailors share their lists, and a late login catches up, in half the messages of 1.3.4',
              complete and sharing <= old_sharing * 0.5 and late <= old_late * 0.5,
              'sharing %d vs %d, late login %d vs %d, Dave sees %s' % (sharing, old_sharing, late, old_late, got))
        print('     three tailors sharing: %d messages (1.3.4: %d); a late login: %d (1.3.4: %d)' % (sharing, old_sharing, late, old_late))
    else:
        check('1.4.0: three tailors share their lists, and a late login catches up', complete, str(got))
    kota, bob = tailor_pair()
    log = []
    run([kota, bob], steps=400, log=log)
    sent = sum(1 for who, _, _ in log if who == 'Kota')
    got = bob.members().get('Kota')
    check('1.4.0: one 60-recipe list with reagents in 7 messages', got == (1, 60) and details_got(bob, 'Tailoring') == 60
          and sent <= 7, 'Bob sees %s after %d messages' % (got, sent))
    # Learning one recipe sends just the change, and its reagents when asked.
    kota.lua.globals().TS_RECIPES = kota.lua.table(*ID_RECIPES)
    kota.fire('TRADE_SKILL_UPDATE')
    log = []
    run([kota, bob], steps=100, log=log)
    got = bob.members().get('Kota')
    kinds = sorted(m[:1] for _, _, m in log)
    check('1.4.0: a new recipe sends only the change, then its reagents once asked', got == (1, 61)
          and kinds == ['D', 'N', 'U'] and details_got(bob, 'Tailoring') == 61, 'Bob sees %s after %s' % (got, kinds))
    # A guildmate who missed the change (holding another list) pulls the whole list instead.
    bob.lua.execute("for _,b in pairs(GuildForgeDB.guilds) do for w,r in pairs(b.members) do if w:find('Kota') then r.recipes.Tailoring={'1'} end end end")
    bob.lua.globals().SlashCmdList.GUILDFORGE('sync')
    run([kota, bob], steps=400)
    check('1.4.0: a guildmate out of step pulls the whole list', bob.members().get('Kota') == (1, 61), str(bob.members().get('Kota')))
    # The Discord bot shows names, not IDs.
    bot, guild, _ = bot_view(bob)
    msg = str(bot.build_crafts(guild, 'Kota', 'Tailoring'))
    check('Discord bot: shows recipe names from GuildForgeNames', 'Tailored Item Number 01' in msg and '61 recipes' in msg
          and 'Recipe 1' not in msg, msg[:200])


if __name__ == '__main__':
    test_load('GuildForge')
    test_load('GuildCraft')
    test_encoding()
    test_sync('normal realm')
    test_sync("realm with an apostrophe (Nek'Rosh)", realm="Nek'Rosh")
    test_sync('Classic answers the chat-lockdown check with 0', restricted=0)
    test_sync('second player logs in later', realm="Nek'Rosh", late=True)
    test_reset()
    test_trainer()
    test_trainer_spells()
    test_trainer_spells_received()
    test_profession_swap(offline=False)
    test_profession_swap(offline=True)
    test_big_profession()
    test_big_guild()
    test_reagents_asked_once()
    test_forever_surnames()
    test_forever_mixed_realms()
    test_forever_restricted()
    test_forever_profession_window()
    test_unknown_sorted()
    test_message_log()
    test_discord_bot()
    test_forever_cooldowns()
    test_transmute_longest()
    test_filtered_scan_warns_once()
    test_update_notice()
    test_tab_clears_search()
    test_guild_bank_hidden()
    test_guild_bank_requests()
    test_guild_news()
    test_profession_named_differently()
    test_request_board()
    test_bind_on_pickup()
    test_spanish_client()
    test_profession_names()
    test_filters()
    test_welcome()
    test_translations()
    old = old_source()
    test_efficiency(old)
    if old:
        test_older_versions(old)
    else:
        print('SKIP older-version tests (needs the git history for 1.3.4)')
    print('\n%d failed' % len(failures) if failures else '\nall passed')
    sys.exit(1 if failures else 0)
