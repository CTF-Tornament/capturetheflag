local hud = mhud.init()

local FLAG_SAFE             = {color = 0xFFFFFF, text = "Punch the enemy flags! Protect your flag!"         }
local FLAG_STOLEN           = {color = 0xFF0000, text = "Kill %s, they've got your flag!"                   }
local FLAG_STOLEN_YOU       = {color = 0x22BB22, text = "You've got a flag! Run back and punch your flag!"  }
local FLAG_STOLEN_TEAMMATE  = {color = 0x22BB22, text = "Protect teammates %s! They have the enemy flag!"   }
local BOTH_FLAGS_STOLEN     = {color = 0xFF0000, text = "Kill %s to allow teammates %s to capture the flag!"}
local BOTH_FLAGS_STOLEN_YOU = {color = 0xFF0000, text = "You can't capture that flag until %s is killed!"   }
local OTHER_FLAG_STOLEN     = {color = 0xAA00FF, text = "Kill %s, they've got some flags!"                  }

ctf_modebase.flag_huds = {}

local function concat_players(players)
	local list = {}
	for pname in pairs(players) do
		table.insert(list, pname)
	end

	if #list > 0 then
		return table.concat(list, ", ")
	end

	return false
end

local function get_flag_status(you)
	local teamname = ctf_teams.get(you)

	if not teamname then return FLAG_SAFE end

	local enemy_thief = ctf_modebase.flag_taken[teamname]
	local your_thieves = {}
	local other_thieves = {}

	for tname, player in pairs(ctf_modebase.flag_taken) do
		if player.t == teamname then
			your_thieves[player.p] = true
		else
			other_thieves[player.p] = true
		end
	end

	if enemy_thief then
		enemy_thief = enemy_thief.p
	end

	your_thieves = concat_players(your_thieves)
	other_thieves = concat_players(other_thieves)

	local format = function(template, ...)
		return {color = template.color, text=string.format(template.text, ...)}
	end

	if enemy_thief then
		if your_thieves then
			if ctf_modebase.taken_flags[you] then
				return format(BOTH_FLAGS_STOLEN_YOU, enemy_thief)
			else
				return format(BOTH_FLAGS_STOLEN, enemy_thief, your_thieves)
			end
		else
			return format(FLAG_STOLEN, enemy_thief)
		end
	else
		if your_thieves then
			if ctf_modebase.taken_flags[you] then
				return format(FLAG_STOLEN_YOU)
			else
				return format(FLAG_STOLEN_TEAMMATE, your_thieves)
			end
		elseif other_thieves then
			return format(OTHER_FLAG_STOLEN, other_thieves)
		else
			return FLAG_SAFE
		end
	end
end

function ctf_modebase.flag_huds.update_player(player)
	local team = ctf_teams.get(player)

	if not team or (ctf_teams.team[team] and ctf_teams.team[team].not_playing) then
		hud:clear(player)
		return
	end

	local flag_status = get_flag_status(player:get_player_name())

	if hud:exists(player, "flag_status") then
		if hud:get(player, "flag_status").def.text ~= flag_status.text then
			hud_events.new(player, {
				text = flag_status.text,
				color = flag_status.color,
				channel = 2,
			})
		end

		hud:change(player, "flag_status", flag_status)
	else
		hud:add(player, "flag_status", {
			hud_elem_type = "text",
			position = {x = 1, y = 0},
			offset = {x = -6, y = 6},
			alignment = {x = "left", y = "down"},
			text = flag_status.text,
			text_scale = 1,
			color = flag_status.color,
		})

		hud_events.new(player, {
			text = flag_status.text,
			color = flag_status.color,
			channel = 2
		})
	end

	for tname, def in pairs(ctf_map.current_map.teams) do
		local hud_label = "flag_pos:" .. tname

		local base_label = HumanReadable(tname) .. "'s flag"
		if ctf_modebase.flag_captured[tname] then
			base_label = base_label .. " (captured)"
		elseif ctf_modebase.flag_taken[tname] then
			base_label = base_label .. " (taken)"
		end

		if hud:exists(player, hud_label) then
			hud:change(player, hud_label, {waypoint_text = base_label})
		else
			hud:add(player, hud_label, {
				hud_elem_type = "waypoint",
				waypoint_text = base_label,
				color = ctf_teams.team[tname].color_hex,
				world_pos = def.flag_pos,
			})
		end
	end
end

local function update()
	for _, player in pairs(minetest.get_connected_players()) do
		ctf_modebase.flag_huds.update_player(player)
	end
end

local player_timers = {}

local function get_team_players(pname)
	local result = {}
	local team = ctf_teams.get(pname)

	if not team then return result end

	for _, p in pairs(minetest.get_connected_players()) do
		local name = p:get_player_name()
		if ctf_teams.get(name) == team then
			table.insert(result, name)
		end
	end

	return result
end

local function update_timer(pname)
	if player_timers[pname] then
		local timeleft = player_timers[pname]

		if timeleft <= 1 then
			ctf_modebase.drop_flags(minetest.get_player_by_name(pname))
			ctf_modebase:get_current_mode().recent_rankings.add(pname, {score = 30})
		else
			player_timers[pname] = timeleft - 1

			local text = string.format("%dm %ds left to capture", math.floor(timeleft / 60), math.floor(timeleft % 60))
			local text2 = string.format(pname .. " capture time: %dm %ds", math.floor(timeleft / 60), math.floor(timeleft % 60))
				if hud:exists(pname, "flag_timer") then
					hud:change(pname, "flag_timer", {text = text})
				end

			for _, member in ipairs(get_team_players(pname)) do
				if hud:exists(member, "flag_timer_team") then
					hud:change(member, "flag_timer_team", {text = text2})
				end
			end

			for _, enemies in ipairs(core.get_connected_players()) do
				if hud:exists(enemies, "flag_timer_enemy") then
					hud:change(enemies, "flag_timer_enemy", {text = text2 .. " (enemy)"})
				end
			end

			minetest.after(1, update_timer, pname)
		end
	end
end

function ctf_modebase.flag_huds.track_capturer(player, time)
	player = PlayerName(player)
	local team_name = ctf_teams.get(player)
	local pteam = ctf_teams.online_players[team_name].players
	local enemy_team = {}
	for opponents, data in pairs(ctf_teams.online_players) do
		if opponents ~= team_name then
			for name in pairs(data.players) do
				local player = minetest.get_player_by_name(name)
				table.insert(enemy_team, player)
			end
		end
	end
	if not player_timers[player] then
		player_timers[player] = time + 1

		hud:add(player, "flag_timer", {
			hud_elem_type = "text",
			position = {x = 0.5, y = 0},
			alignment = {x = "center", y = "down"},
			color = 0xFF0000,
			text_scale = 2
		})

		for _, member in ipairs(get_team_players(player)) do
			if not hud:exists(member, "flag_timer_team") and not hud:exists(member, "flag_timer") then
				hud:add(member, "flag_timer_team", {
					hud_elem_type = "text",
					position = {x = 0.5, y = 0},
					alignment = {x = "center", y = "down"},
					color = 0x22BB22,
					text_scale = 2
				})
			end
		end
		for enemies in ipairs(core.get_connected_players()) do
			local teams = ctf_teams.online_players
			if not hud:exists(enemies, "flag_timer_enemy") and enemy_team[enemies] then
				hud:add(enemies, "flag_timer_enemy", {
					hud_elem_type = "text",
					position = {x = 0.93, y = 0.04},
					alignment = {x = "center", y = "down"},
					color = 0xBB2222,
					text_scale = 1
				})
			end
			if not hud:exists(enemies, "flag_timer_enemy_1") and not teams[enemies] then
				hud:add(enemies, "flag_timer_enemy_1", {
					hud_elem_type = "text",
					position = {x = 0.93, y = 0.04},
					alignment = {x = "center", y = "down"},
					color = 0xBB2222,
					text_scale = 1
				})
			elseif hud:exists(enemies, "flag_timer_enemy_2") and not teams[enemies] then
				hud:add(enemies, "flag_timer_enemy_2", {
					hud_elem_type = "text",
					position = {x = 0.93, y = 0.04},
					alignment = {x = "center", y = "down"},
					color = 0xBB2222,
					text_scale = 1
				})
			end
		end


		update_timer(player)
	else
		player_timers[player] = time -- Player already has a flag, just reset their capture timer
	end

	update()
end

function ctf_modebase.flag_huds.untrack_capturer(player)
	player = PlayerName(player)

	local members = get_team_players(player)

	player_timers[player] = nil

	for _, member in ipairs(members) do
		if not player_timers[member] and hud:exists(member, "flag_timer_team") then
			hud:remove(member, "flag_timer_team")
		elseif not player_timers[member] and hud:exists(member, "flag_timer") then
			hud:remove(member, "flag_timer")
		end
	end

	update()
end

