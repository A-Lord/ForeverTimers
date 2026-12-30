-- Settings are character-local. Profile text contains only allowlisted values.
local _,ns = ...
local themes = {"Forever","Classic","Minimal","Class"}
local ranges = {
  width={110,400,10}, height={12,40,1}, buffWidth={110,400,10},
  buffHeight={12,40,1}, maxBars={1,40,1}, scale={.5,3,.1}, warning={0,15,.5}
}
local presets = {
  DRUID={8921,5570}, HUNTER={1978}, WARLOCK={172,980,348}, PRIEST={589},
  WARRIOR={772}, ROGUE={703,1943}, SHAMAN={8050}, MAGE={11366},
  PALADIN={}
}
local function isTheme(value)
  for _,theme in ipairs(themes) do if value == theme then return true end end
end

function ns.setup(ui)
  local db,defaults = ui.db,ui.defaults
  local panel,refresh,edit,restoreLock
  local function changed()
    ui.update()
    if refresh then refresh() end
  end
  local function preset(kind)
    local class = select(2,UnitClass("player"))
    db.watch = {}
    local ids = presets[class] or {}
    if class == "DRUID" and kind == "feral" then ids = {1079,1822} end
    for _,id in ipairs(ids) do db.watch[id] = true end
    db.extras = true
    changed()
  end

  local function export()
    local tokens = {}
    for key,value in pairs(db) do
      if ranges[key] or key == "theme" or (type(defaults[key])=="boolean" and key~="demo") then
        tokens[#tokens+1] = key.."="..tostring(value)
      end
    end
    for _,key in ipairs({"watch","black","warnings","caps","colors"}) do
      for id,value in pairs(db[key]) do
        tokens[#tokens+1] = key.."."..id.."="..(key=="black" and "true" or tostring(value))
      end
    end
    table.sort(tokens)
    return "FT1;"..table.concat(tokens,";")
  end

  local function import(str)
    if #str>12000 or str:sub(1,4)~="FT1;" then return false end
    local config = {watch={},black={},warnings={},caps={},colors={}}
    for token in str:sub(5):gmatch("[^;]+") do
      local key,value = token:match("^(%a+)=([%w%.]+)$")
      if key and ranges[key] then
        local n = tonumber(value)
        if not n or n<ranges[key][1] or n>ranges[key][2] or
            (key~="scale" and key~="warning" and n%1~=0) then return false end
        config[key] = n
      elseif key=="theme" and isTheme(value) then config.theme = value
      elseif key and key~="demo" and type(defaults[key])=="boolean" and
          (value=="true" or value=="false") then config[key] = value=="true"
      else
        local field,id,v = token:match("^(%a+)%.(%d+)=(%w+%.?%w*)$")
        id = tonumber(id)
        if not id or id<1 or id>99999999 then return false end
        if field=="colors" and v:match("^%x%x%x%x%x%x$") then config.colors[id]=v
        elseif field=="watch" and v=="true" then config.watch[id]=true
        elseif field=="black" and v=="true" then config.black[id]=ui.name(id,id) or ("#"..id)
        elseif field=="warnings" and tonumber(v) and tonumber(v)>=0 and tonumber(v)<=15 then config.warnings[id]=tonumber(v)
        elseif field=="caps" and tonumber(v) and tonumber(v)>=1 and tonumber(v)<=999 then config.caps[id]=tonumber(v)
        else return false end
      end
    end
    if not config.theme or not config.width then return false end
    db.buffWidth,db.buffHeight=nil,nil
    for k,v in pairs(config) do db[k]=v end
    changed()
    return true
  end
  ns.profile = {export=export,import=import,preset=preset}

  local function create()
    -- Icon palette: #191925 navy, #59c4e7 cyan, #fff1cf cream.
    local palette = {
      navy = { .098, .098, .145 },
      cyan = { .349, .769, .906 },
      cream = { 1, .945, .812 },
    }
    local function rgba(name, alpha)
      local c = palette[name]
      return c[1], c[2], c[3], alpha or 1
    end
    panel = CreateFrame("Frame","ForeverTimersOptions",UIParent)
    panel:SetSize(464,500)
    panel:SetPoint("CENTER",UIParent,"CENTER",-230,0)
    panel:SetFrameStrata("DIALOG")
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:SetMovable(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart",function(self) self:StartMoving() end)
    panel:SetScript("OnDragStop",function(self) self:StopMovingOrSizing() end)
    local bg = panel:CreateTexture(nil,"BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(rgba("navy",.98))
    local accent = panel:CreateTexture(nil,"ARTWORK")
    accent:SetPoint("TOPLEFT")
    accent:SetSize(464,3)
    accent:SetColorTexture(rgba("cyan",1))
    local function label(parent,x,y,title)
      local l = parent:CreateFontString(nil,"OVERLAY","GameFontNormal")
      l:SetPoint("TOPLEFT",x,-y)
      l:SetText(title)
      l:SetTextColor(rgba("cream",1))
      return l
    end
    local function button(parent,x,y,w,title,click)
      local b = CreateFrame("Button",nil,parent)
      b:SetSize(w,24)
      b:SetPoint("TOPLEFT",x,-y)
      b:EnableMouse(true)
      local border = b:CreateTexture(nil,"BACKGROUND")
      border:SetAllPoints()
      border:SetColorTexture(rgba("cyan",.7))
      local fill = b:CreateTexture(nil,"BACKGROUND")
      fill:SetPoint("TOPLEFT",1,-1)
      fill:SetPoint("BOTTOMRIGHT",-1,1)
      fill:SetColorTexture(rgba("navy",1))
      b.fill = fill
      b.border = border
      b.active = false
      local text = b:CreateFontString(nil,"OVERLAY","GameFontNormal")
      text:SetPoint("CENTER")
      text:SetTextColor(rgba("cream",1))
      b.label = text
      b.SetText = function(self,value)
        self.text = value
        self.label:SetText(value)
      end
      b.GetText = function(self) return self.text or "" end
      b.setActive = function(self,active)
        self.active = active
        if active then
          self.fill:SetColorTexture(rgba("cyan",.85))
          self.border:SetColorTexture(rgba("cyan",1))
          self.label:SetTextColor(rgba("navy",1))
        else
          self.fill:SetColorTexture(rgba("navy",1))
          self.border:SetColorTexture(rgba("cyan",.7))
          self.label:SetTextColor(rgba("cream",1))
        end
      end
      b:SetScript("OnEnter",function(self)
        if not self.active then self.fill:SetColorTexture(rgba("cyan",.28)) end
      end)
      b:SetScript("OnLeave",function(self)
        if not self.active then self.fill:SetColorTexture(rgba("navy",1)) end
      end)
      b:SetScript("OnClick",click)
      b:SetText(title)
      return b
    end
    label(panel,18,19,"ForeverTimers   /   "..UnitClass("player"))
    button(panel,380,12,68,"Close",function() panel:Hide() end)
    local pages,bindings,tabs = {},{},{}
    local function page(index,title)
      local p = CreateFrame("Frame",nil,panel)
      p:SetSize(430,340)
      p:SetPoint("TOPLEFT",16,-91)
      pages[index]=p
      if index>1 then p:Hide() end
      local tab = button(panel,16+(index-1)*109,50,105,title,function()
        for _,other in ipairs(pages) do other:Hide() end
        p:Show()
        for i,tabButton in ipairs(tabs) do tabButton:setActive(i==index) end
      end)
      tabs[index]=tab
      tab:setActive(index==1)
      return p
    end
    local general = page(1,"Tracking")
    local style = page(2,"Appearance")
    local spells = page(3,"Spells")
    local profile = page(4,"Profiles")
    local function toggle(parent,x,y,key,title)
      local b = button(parent,x,y,210,"",function() db[key]=not db[key] changed() end)
      bindings[#bindings+1]=function() b:SetText(title..(db[key] and "  |cff59c4e7On|r" or "  |cfffff1cfOff|r")) end
    end
    for i,item in ipairs({
      {"enabled","Timers"},{"buffs","Player buffs"},{"debuffs","Target effects"},{"pin","Pin current target"},
      {"compact","Compact secondary"},{"sources","Source symbols"},{"alerts","Refresh warnings"},
      {"sound","Warning sound"},{"extras","Other player debuffs"},{"hots","Friendly target buffs"},
      {"fade","Fade transitions"},{"lock","Lock anchors"},{"castLead","Include cast time"},
      {"minimap","Minimap button"}
    }) do toggle(general,(i-1)%2*218,math.floor((i-1)/2)*36,item[1],item[2]) end
    label(general,4,256,"Source symbols     + Read     * Learned     ~ Estimated")
    label(general,4,288,"Extra effects require readable auras. Missing checks")
    label(general,4,307,"pause while the client restricts aura data.")
    local theme = button(style,0,0,428,"",function()
      for i,name in ipairs(themes) do
        if name==db.theme then db.theme=themes[i%#themes+1] break end
      end
      changed()
    end)
    for i,item in ipairs({{"width","Target width"},{"height","Target height"},{"buffWidth","Buff width","width"},
        {"buffHeight","Buff height","height"},{"maxBars","Bar limit"},{"scale","Scale"},{"warning","Warning seconds"}}) do
      local key,title,fallback = unpack(item)
      local bounds = ranges[key]
      local function value() return db[key] or db[fallback] end
      local function step(direction)
        db[key]=math.min(bounds[2],math.max(bounds[1],math.floor((value()+direction*bounds[3])*10+.5)/10))
        changed()
      end
      local y = i*39
      local l = label(style,6,y+5,title)
      button(style,330,y,42,"-",function() step(-1) end)
      button(style,385,y,42,"+",function() step(1) end)
      bindings[#bindings+1]=function() l:SetText(title.."     "..value()) end
    end
    local function input(parent,x,y,width)
      local box = CreateFrame("EditBox",nil,parent,"InputBoxTemplate")
      box:SetPoint("TOPLEFT",x,-y)
      box:SetSize(width,26)
      box:SetAutoFocus(false)
      box:SetScript("OnEscapePressed",function(self) self:ClearFocus() end)
      return box
    end
    local ids,index = {},1
    local function collect()
      local found = {}
      for _,list in ipairs({ui.spells,db.watch,db.learned,db.black}) do
        for id in pairs(list) do found[ui.base[id] or id]=true end
      end
      for _,block in pairs(ui.blocks) do
        if not db.demo then
          for _,bar in pairs(block.bars) do found[bar.aura.baseID or bar.aura.spellId]=true end
        end
      end
      ids={}
      for id in pairs(found) do ids[#ids+1]=id end
      table.sort(ids)
    end
    local selected = label(spells,6,6,"")
    local idBox = input(spells,65,41,108)
    local function move(delta)
      collect()
      if #ids==0 then return end
      index=(index-1+delta)%#ids+1
      idBox:SetText(tostring(ids[index]))
      refresh()
    end
    button(spells,0,42,45,"<",function() move(-1) end)
    button(spells,185,42,45,">",function() move(1) end)
    button(spells,245,42,180,"Select spell ID",function() refresh() end)
    local function current()
      local id = tonumber(idBox:GetText())
      if id and id%1==0 and id>0 and id<100000000 then return ui.base[id] or id end
    end
    local hide = button(spells,0,87,210,"",function()
      local id=current()
      if id then
        if db.black[id] then db.black[id]=nil else db.black[id]=ui.name(id,id) or ("#"..id) end
        changed()
      end
    end)
    local watch = button(spells,218,87,210,"",function()
      local id=current()
      if id then db.watch[id]=not db.watch[id] or nil changed() end
    end)
    local fields = {}
    for i,item in ipairs({{"colors","Color (RRGGBB)"},{"warnings","Warning (0-15 sec)"},{"caps","Gold stack count"}}) do
      local y=90+i*42
      label(spells,5,y+6,item[2])
      fields[item[1]]=input(spells,250,y,170)
    end
    button(spells,0,270,427,"Apply spell overrides  /  blank restores default",function()
      local id=current()
      if not id then return end
      local hex,w,c=fields.colors:GetText(),fields.warnings:GetText(),fields.caps:GetText()
      if hex~="" and not hex:match("^%x%x%x%x%x%x$") or
          w~="" and (not tonumber(w) or tonumber(w)<0 or tonumber(w)>15) or
          c~="" and (not tonumber(c) or tonumber(c)<1 or tonumber(c)>999 or tonumber(c)%1~=0) then
        ui.print("Check color, seconds and stack count (1-999).")
        return
      end
      db.colors[id],db.warnings[id],db.caps[id]=hex~="" and hex or nil,tonumber(w),tonumber(c)
      changed()
    end)
    label(profile,4,6,"Character settings   /   paste a profile below")
    edit=input(profile,10,37,412)
    button(profile,0,80,209,"Export",function()
      edit:SetText(export()) edit:SetFocus() edit:HighlightText()
    end)
    button(profile,218,80,209,"Import",function()
      ui.print(import(edit:GetText()) and "Profile applied" or "Invalid profile")
    end)
    label(profile,4,144,"Replace missing-effect list with class defaults")
    button(profile,0,175,209,"Class preset",function() preset() end)
    if select(2,UnitClass("player"))=="DRUID" then
      button(profile,218,175,209,"Feral preset",function() preset("feral") end)
    end
    button(profile,0,265,427,"Restore default settings and positions",function()
      for key,value in pairs(defaults) do
        if key~="learned" then db[key]=type(value)=="table" and {} or value end
      end
      db.buffWidth,db.buffHeight=nil,nil
      SlashCmdList.FOREVERTIMERS("reset")
      changed()
    end)
    local preview=button(panel,16,450,210,"",function() SlashCmdList.FOREVERTIMERS("demo") refresh() end)
    button(panel,234,450,210,"Move anchors",function()
      if restoreLock==nil then restoreLock=db.lock end
      db.lock=false db.demo=true changed()
    end)
    refresh=function()
      for _,fn in ipairs(bindings) do fn() end
      preview:SetText(db.demo and "End preview" or "Live preview")
      theme:SetText("Theme    /    "..db.theme)
      local id=current()
      selected:SetText(id and ((ui.name(id,id) or "Spell").."   #"..id) or "Enter a spell ID")
      hide:SetText(id and db.black[id] and "Show spell" or "Hide spell")
      watch:SetText(id and db.watch[id] and "Stop missing check" or "Check if missing")
      for key,box in pairs(fields) do box:SetText(tostring(db[key][id] or "")) end
    end
    move(0)
    panel:SetScript("OnHide",function()
      if restoreLock~=nil then db.lock=restoreLock restoreLock=nil changed() end
      if db.demo then SlashCmdList.FOREVERTIMERS("demo") end
    end)
  end
  ns.closeConfig=function() if panel then panel:Hide() end end
  ns.config=function()
    if InCombatLockdown and InCombatLockdown() then ui.print("Settings are available outside combat.") return end
    if not panel then create()
    elseif panel:IsShown() then panel:Hide() return end
    refresh()
    panel:Show()
  end
end
