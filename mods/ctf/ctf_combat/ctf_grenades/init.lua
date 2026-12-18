local S = minetest.get_translator(minetest.get_current_modname())

ctf_grenades = {}

-- Amount of distance at which damage can reach a player through solid nodes
local PENETRATION_DIST = 1.2

-- Linear damage falloff: damage_max at dist 0, damage_min at explode_radius.
local function calc_damage(def, dist)
	local radius = def.explode_radius
	local dmax = def.damage_max
	local dmin = def.damage_min

	dmin = math.max(dmin, 0)
	if dist >= radius then return dmin end

	if dist <= 0 then return dmax end

	return math.max(dmin, dmax - (dmax - dmin) * (dist / radius))
end

function ctf_grenades.check_hit(pos1, pos2, obj, radius)
	local dist = pos1:distance(pos2)

	-- Out of range
	if dist > radius then
		return false
	end

	-- Any cover between blast and victim sits inside the penetration shell,
	-- so nothing can block it.
	if dist <= PENETRATION_DIST then
		return true
	end

	local ray = minetest.raycast(pos1, pos2, true, false)
	local hit = ray:next()

	-- Skip collisions until we've gone past PENETRATION_DIST
	-- Skip object collisions
	local first_hitpos = false
	while hit do
		if hit.type == "node" then
			local ndef = minetest.registered_nodes[minetest.get_node(hit.under).name]

			if ndef and ndef.walkable then
				if not first_hitpos then
					first_hitpos = hit.intersection_point
				elseif first_hitpos:distance(hit.intersection_point) > PENETRATION_DIST then
					return false
				end
			end
		elseif hit.type == "object" and hit.ref == obj then
			if not first_hitpos or first_hitpos:distance(hit.intersection_point) <= PENETRATION_DIST then
				return true
			else
				return false
			end
		end

		hit = ray:next()
	end

	return false
end

local function remove_flora(pos, radius)
	local pos1 = vector.subtract(pos, radius)
	local pos2 = vector.add(pos, radius)

	for _, p in ipairs(minetest.find_nodes_in_area(pos1, pos2, {
		"group:flora", "group:mushroom", "default:snow", "group:grenade_breakable"
	})) do
		if vector.distance(pos, p) <= radius then
			minetest.remove_node(p)
		end
	end
end

local fragdef = {
	description = S("Frag grenade (Kills anyone near blast)"),
	image = "grenades_frag.png",
	explode_radius = 7.8,
	damage_max = 26,
	damage_min = 0,
	on_collide = function()
		return true
	end,
	on_explode = function(def, obj, pos, name)
		if not name or not pos then return end

		local player = minetest.get_player_by_name(name)
		if not player then return end

		local radius = def.explode_radius

		minetest.add_particlespawner({
			amount = 20,
			time = 0.5,
			minpos = vector.subtract(pos, radius),
			maxpos = vector.add(pos, radius),
			minvel = {x = 0, y = 5, z = 0},
			maxvel = {x = 0, y = 7, z = 0},
			minacc = {x = 0, y = 1, z = 0},
			maxacc = {x = 0, y = 1, z = 0},
			minexptime = 0.3,
			maxexptime = 0.6,
			minsize = 7,
			maxsize = 10,
			collisiondetection = true,
			collision_removal = false,
			vertical = false,
			texture = "grenades_smoke.png",
		})

		minetest.add_particle({
			pos = pos,
			velocity = {x=0, y=0, z=0},
			acceleration = {x=0, y=0, z=0},
			expirationtime = 0.3,
			size = 15,
			collisiondetection = false,
			collision_removal = false,
			object_collision = false,
			vertical = false,
			texture = "grenades_boom.png",
			glow = 10
		})

		minetest.sound_play("grenades_explode", {
			pos = pos,
			gain = 1.0,
			max_hear_distance = 64,
		})

		remove_flora(pos, radius/2)

		for _, v in pairs(minetest.get_objects_inside_radius(pos, radius)) do
			if v:is_player() and v:get_hp() > 0 and v:get_properties().pointable then
				local footpos = vector.offset(v:get_pos(), 0, 0.1, 0)
				local headpos = vector.offset(v:get_pos(), 0, v:get_properties().eye_height, 0)
				local footdist = vector.distance(pos, footpos)
				local headdist = vector.distance(pos, headpos)

				-- Check the closest distance first, then the farther one.
				-- Damage uses the distance of the ray that actually succeeded.
				local target_head = footdist >= headdist

				local hit_dist
				if ctf_grenades.check_hit(pos, target_head and headpos or footpos, v, radius) then
					hit_dist = target_head and headdist or footdist
				elseif ctf_grenades.check_hit(pos, target_head and footpos or headpos, v, radius) then
					hit_dist = target_head and footdist or headdist
				end

				if hit_dist then
					v:punch(player, 1, {
						punch_interval = 1,
						damage_groups = {
							grenade = 1,
							fleshy = calc_damage(def, hit_dist)
						}
					}, nil)
				end
			end
		end
	end,
}

grenades.register_grenade("ctf_grenades:frag", fragdef)

-- Smoke Grenade

local sounds = {}
local SMOKE_GRENADE_TIME = 30

grenades.register_grenade("ctf_grenades:smoke", {
	description = S("Smoke grenade (Generates smoke around blast site)"),
	image = "grenades_smoke_grenade.png",
	on_collide = function()
		return true
	end,
	on_explode = function(def, obj, pos, pname)
		local player = minetest.get_player_by_name(pname)
		if not player or not pos then return end

		local pteam = ctf_teams.get(pname)

		if pteam then
			for flagteam, team in pairs(ctf_map.current_map.teams) do
				if not ctf_modebase.flag_captured[flagteam] and team.flag_pos then
					local distance_from_flag = vector.distance(pos, team.flag_pos)
					if distance_from_flag <= 15 and pteam == flagteam then
						minetest.chat_send_player(pname, S("You can't explode smoke grenades so close to a flag!"))
						if player:get_hp() <= 0 then
							-- Drop the nade at its explode point if the thrower is dead
							-- Fixes https://github.com/MT-CTF/capturetheflag/issues/1160
							minetest.add_item(pos, ItemStack("ctf_grenades:smoke"))
						else
							-- Add the nade back into the thrower's inventory
							player:get_inventory():add_item("main", "ctf_grenades:smoke")
						end
						return
					end
				end
			end
		end

		minetest.sound_play("grenades_glasslike_break", {
			pos = pos,
			gain = 1.0,
			max_hear_distance = 32,
		})

		local hiss = minetest.sound_play("grenades_hiss", {
			pos = pos,
			gain = 1.0,
			loop = true,
			max_hear_distance = 32,
		})
		sounds[hiss] = true

		minetest.after(SMOKE_GRENADE_TIME, function()
			sounds[hiss] = nil
			minetest.sound_stop(hiss)
		end)

		local particletexture = "grenades_smoke.png^[noalpha^[mask:grenades_smoke_mask.png"
		for i = 0, 5, 1 do
			minetest.add_particlespawner({
				amount = 40,
				time = SMOKE_GRENADE_TIME + 3,
				minpos = vector.subtract(pos, 2),
				maxpos = vector.add(pos, 2),
				minvel = {x = 0, y = 2, z = 0},
				maxvel = {x = 0, y = 3, z = 0},
				minacc = {x = 1, y = 0.2, z = 1},
				maxacc = {x = 1, y = 0.2, z = 1},
				minexptime = 1,
				maxexptime = 1,
				minsize = 125,
				maxsize = 140,
				collisiondetection = false,
				collision_removal = false,
				vertical = false,
				texture = particletexture,
			})
		end
	end,
	particle = {
		image = "grenades_smoke.png",
		life = 1,
		size = 4,
		glow = 0,
		interval = 0.3,
	}
})

ctf_api.register_on_match_end(function()
	for sound in pairs(sounds) do
		minetest.sound_stop(sound)
	end
	sounds = {}
end)
