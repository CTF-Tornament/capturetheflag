local S = minetest.get_translator(minetest.get_current_modname())

local donate_timer = {}

ctf_api.register_on_match_end(function()
	donate_timer = {}
end)

ctf_core.register_chatcommand_alias("donate", "d", {
	description = S("Donate your match score to your teammate")..
			"\n"..S("Can be used only once in 2.5 minutes")..
			"\n"..S("Replace <score> with :max or any negative number to donate the maximum amount"),
	params = S("<name [name2 name3 ...]> <score> [message]"),
	func = function(name, param)
		local current_mode = ctf_modebase:get_current_mode()
		if not current_mode or not ctf_modebase.match_started then
			return false, S("The match hasn't started yet!")
		end

		local pnames, score, dmessage = {}, 0, ""
		local pcount, ismessage = 0, false

		for p in string.gmatch(param, "%S+") do
			if ismessage then
				dmessage = dmessage .. " " .. p
			elseif ctf_core.to_number(p) and score == 0 then
				score = p
			elseif p == ":max" and score == 0 then
				score = -1
			else
				local team = ctf_teams.get(p)
				if not team and pcount > 0 then
					dmessage = dmessage .. p
					ismessage = true
				else
					if pnames[p] then
						return false, S("You cannot donate more than once to the same person.")
					end

					if p == name then
						return false, S("You cannot donate to yourself!")
					end

					if not minetest.get_player_by_name(p) then
						return false, S("Player @1 is not online!", p)
					end

					if team ~= ctf_teams.get(name) then
						return false, S("Player @1 is not on your team!", p)
					end

					pnames[p] = team
					pcount = pcount + 1
				end
			end
		end

		if pcount == 0 then
			return false, S("You should provide the player name!")
		end

		score = ctf_core.to_number(score)
		if not score then
			return false, S("You should provide score amount!")
		end
		score = math.floor(score)

		local cur_score = current_mode.recent_rankings.get(name).score or 0
		if score < 0 then
			score = math.floor(cur_score / 2 / pcount)
		end

		if score < 5 then
			return false, S("You should donate at least 5 score!")
		end

		local scoretotal = score * pcount
		if scoretotal > cur_score / 2 then
			return false, S("You can donate only half of your match score!")
		end

		if donate_timer[name] and donate_timer[name] + 150 > os.time() then
			local time_diff = donate_timer[name] + 150 - os.time()
			return false, S(
				"You can donate only once in 2.5 minutes! You can donate again in @1m @2s.",
				math.floor(time_diff / 60),
				time_diff % 60
			)
		end

		dmessage = (dmessage and dmessage ~= "") and (": " .. dmessage) or ""
		if #dmessage > 50 then
			return false, S("The donation message is") .. " " .. (#dmessage - 50) .. " " .. S("chars too long!")
		end

		current_mode.recent_rankings.add(name, {score = -scoretotal}, true)
		local names = ""
		for pname in pairs(pnames) do
			current_mode.recent_rankings.add(pname, {score = score}, true)
			minetest.log("action", S(
				"Player '@1' donated @2 score to player '@3'", name, score, pname
			))
			names = names .. pname .. ", "
		end
		names = names:sub(1, -3)
		if pcount > 2 then
			names = string.gsub(names, ", (%S+)$", ", and %1")
		elseif pcount > 1 then
			names = string.gsub(names, ", (%S+)$", " and %1")
		end

		donate_timer[name] = os.time()
		local donate_text = S("@1 donated @2 score to @3@4", name, score, names, dmessage)
		minetest.chat_send_all(minetest.colorize("#00EEFF", donate_text))
		ctf_modebase.announce(minetest.get_translated_string("en", donate_text))
		return true
	end
})
