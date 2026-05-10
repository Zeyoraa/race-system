-- Discord: fearlixiaa | Roblox: Aorqnot

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RacingEvents = ReplicatedStorage
	:WaitForChild("RemoteEvents")
	:WaitForChild("RacingEvents")

local RaceInviteOpen = RacingEvents:WaitForChild("RaceInviteOpen")
local RaceInviteUpdate = RacingEvents:WaitForChild("RaceInviteUpdate")
local RaceInviteClose = RacingEvents:WaitForChild("RaceInviteClose")
local RaceInviteResponse = RacingEvents:WaitForChild("RaceInviteResponse")
local RaceInviteQueueCount = RacingEvents:WaitForChild("RaceInviteQueueCount")
local RacePlacements = RacingEvents:WaitForChild("RacePlacements")


local NotificationService = require(
	game.ServerScriptService.Scripts.Services.NotificationService.NotificationService
)

local DataManager = require(game.ServerScriptService.Data.DataManager)
local RewardService = require(game.ServerScriptService.Scripts.RewardService)

--- Remote Events
local RaceCountdownEvent = RacingEvents:WaitForChild("RaceCountdown")
local RaceResultEvent = RacingEvents:WaitForChild("RaceResult")


local MainRaceFolder = workspace:WaitForChild("New Map"):WaitForChild("MainRace")
local StartPositionsFolder = MainRaceFolder:WaitForChild("StartPositions")
local FinishPart = MainRaceFolder:WaitForChild("FinishTouchPart")
local ReturnSpawn = workspace:WaitForChild("New Map"):WaitForChild("SpawnStuff"):WaitForChild("SpawnLocation")

-- Customizable Variables
local INVITE_INTERVAL = 120
local INVITE_DURATION = 15
local MIN_PLAYERS_TO_START = 2
local MAX_RACERS = 8
local RACE_DURATION = 60
local raceTimerToken = 0
local raceStartCount = 0

local inviteActive = false
local raceActive = false
local finishDebounce = false

local joinedPlayers = {}
local respondedPlayers = {}
local activeRacers = {}
local finishedPlayers = {}
local storedMovement = {}

local finishOrder = {}
local racerFinishedLookup = {}

-- Ensures player still exists in the server
local function isValidPlayer(player)
	return player and player.Parent == Players
end

-- Loops through all players who accepted the race invite
local function getJoinedCount()
	local count = 0

	for player, didJoin in pairs(joinedPlayers) do
		if didJoin and isValidPlayer(player) then
			count += 1
		end
	end

	return count
end

-- Updates client with # of players enrolled in the race
local function broadcastQueueCount()
	local count = getJoinedCount()

	for _, player in ipairs(Players:GetPlayers()) do
		RaceInviteQueueCount:FireClient(player, count, MAX_RACERS)
	end
end


local function getPlayerFromHit(hit)
	if not hit or not hit.Parent then return nil end
	local character = hit.Parent
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then return nil end
	return Players:GetPlayerFromCharacter(character)
end

-- Sorts racers in ordered start positions
local function getStartPositions()
	local positions = StartPositionsFolder:GetChildren()

	table.sort(positions, function(a, b)
		return tonumber(a.Name) < tonumber(b.Name)
	end)

	return positions
end

local function isActiveRacer(player)
	for _, racer in ipairs(activeRacers) do
		if racer == player then
			return true
		end
	end
	return false
end

-- Function stores old walkspeed + jumppower to reapply after the freeze duration
local function freezePlayer(player, shouldFreeze)
	if not player or not player.Character then return end

	local humanoid = player.Character:FindFirstChildOfClass("Humanoid")
	local hrp = player.Character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not hrp then return end

	if shouldFreeze then
		if not storedMovement[player] then
			storedMovement[player] = {
				WalkSpeed = humanoid.WalkSpeed,
				JumpPower = humanoid.JumpPower,
				AutoRotate = humanoid.AutoRotate,
			}
		end

		humanoid.WalkSpeed = 0
		humanoid.JumpPower = 0
		humanoid.AutoRotate = false
		hrp.Anchored = true
	else
		local old = storedMovement[player]

		hrp.Anchored = false

		if old then
			humanoid.WalkSpeed = old.WalkSpeed
			humanoid.JumpPower = old.JumpPower
			humanoid.AutoRotate = old.AutoRotate
			storedMovement[player] = nil
		else
			-- fallback only
			humanoid.WalkSpeed = math.max(humanoid.WalkSpeed, 16)
			humanoid.JumpPower = 50
			humanoid.AutoRotate = true
		end
	end
end

local function teleportToReturnSpawn(player)
	if not player or not player.Character then return end

	local hrp = player.Character:FindFirstChild("HumanoidRootPart")
	if hrp then
		hrp.CFrame = ReturnSpawn.CFrame + Vector3.new(0, 3, 0) -- +3 Y to not be stuck in the part.
	end
end

-- Resets the invite data for after the join window closes by looping through all joinedplayers and setting attribute to false. (Also resets tables)
local function resetInviteState()
	inviteActive = false

	for player, _ in pairs(joinedPlayers) do
		if player then
			player:SetAttribute("InRaceQueue", false)
		end
	end

	joinedPlayers = {}
	respondedPlayers = {}
end


-- Clears all race data and teleports racers back to spawn
local function resetRaceState()
	raceTimerToken += 1
	raceStartCount = 0

	for _, player in ipairs(activeRacers) do
		player:SetAttribute("InRace", false)
		freezePlayer(player, false)
		teleportToReturnSpawn(player)
	end
	
	-- Tables reset
	activeRacers = {}
	finishedPlayers = {}
	storedMovement = {}
	finishOrder = {}
	racerFinishedLookup = {}
	raceActive = false
	finishDebounce = false
end

-- adds all players who joined to a table. 
local function getJoinedList()
	local joinedList = {}

	for player, didJoin in pairs(joinedPlayers) do
		if didJoin and isValidPlayer(player) then
			table.insert(joinedList, player)
		end
	end

	local startPositions = getStartPositions()
	
	--removes players if they are > # lanes
	while #joinedList > #startPositions do
		table.remove(joinedList)
	end

	return joinedList
end

-- Teleport racers to their correlating lane
local function teleportRacers(racers)
	local startPositions = getStartPositions()

	print("Found start positions:", #startPositions)

	for i, player in ipairs(racers) do
		local spawnPart = startPositions[i]
		print("Teleporting", player.Name, "to lane", i, spawnPart and spawnPart.Name)

		if spawnPart and player.Character then
			local hrp = player.Character:FindFirstChild("HumanoidRootPart")
			if hrp then
				hrp.CFrame = spawnPart.CFrame + Vector3.new(0, 3, 0)
			else
				print(player.Name, "has no HRP")
			end
		else
			print("Missing spawnpart or character for", player.Name)
		end
	end
end
------------------ PARTICIPATION UPGRADE----------------------

local function getParticipationLevel(player)
	local profile = DataManager.Profiles[player]
	if not profile then return 0 end

	local upgrades = profile.Data.Upgrades or {}

	if upgrades.Participation3 then
		return 3
	elseif upgrades.Participation2 then
		return 2
	elseif upgrades.Participation then
		return 1
	end

	return 0
end
------------------------------------------------------------

local function getSpeedPrizeBonus(player)
	local profile = DataManager.Profiles[player]
	if not profile then return 0 end

	local upgrades = profile.Data.Upgrades or {}

	if upgrades.SpeedPrize then
		return 5000 -- tweak this
	end

	return 0
end
------------------------------
-- Gives wins based off placement, then adds more based off upgrades owned
local function awardPlacementWins(player, place)
	if not player then return end

	local base = 0

	if place == 1 then -- 1st gets 3 wins
		base = 3
	elseif place == 2 then -- 2nd gets 2 wins
		base = 2
	elseif place == 3 then -- 3rd gets 1 win
		base = 1
	else
		base = 0
	end

	local bonus = getParticipationLevel(player)
	local amount = base + bonus
	
	local bonusSpeed = getSpeedPrizeBonus(player)
	
	if bonusSpeed > 0 then
		RewardService.GiveFlatSpeed(player, bonusSpeed)

		NotificationService.Notify(
			player,
			"+" .. bonusSpeed .. " Speed Prize",
			Color3.fromRGB(255, 255, 255)
		)
	end

	if amount <= 0 then return end

	DataManager.AddWins(player, amount)
	

	if bonus > 0 then
		NotificationService.Notify(
			player,
			"+" .. amount .. " Wins (" .. bonus .. " Bonus)",
			Color3.fromRGB(255, 220, 80)
		)
	else
		NotificationService.Notify(
			player,
			"+" .. amount .. " Wins",
			Color3.fromRGB(255, 220, 80)
		)
	end
end
-- Information sent to the client for podiumGUI
local function getPlacementData()
	local placements = {}

	for place = 1, math.min(3, #finishOrder) do
		local player = finishOrder[place]
		if player then
			table.insert(placements, {
				UserId = player.UserId,
				Name = player.Name,
				Place = place,
			})
		end
	end

	return placements
end

-- Removes finished racers by teleporting them back and clearing them from activeracers.
local function removeRacerFromTrack(player)
	if not player then return end

	player:SetAttribute("InRace", false)

	freezePlayer(player, false)

	if player.Character then
		teleportToReturnSpawn(player)
	end

	for i = #activeRacers, 1, -1 do
		if activeRacers[i] == player then
			table.remove(activeRacers, i)
			break
		end
	end
end

-- Ends the race
local function finalizeRace()
	if not raceActive then return end

	raceActive = false
	finishDebounce = true

	for place = 1, math.min(3, #finishOrder) do
		local player = finishOrder[place]
		if player then
			awardPlacementWins(player, place)
		end
	end

	local placements = getPlacementData()

	for _, player in ipairs(Players:GetPlayers()) do -- sends podium data to client (loops through all players in game)
		RacePlacements:FireClient(player, placements)
	end

	task.wait(5)
	resetRaceState()
	
end

-- Stops races from overlapping
local function startRaceTimer()
	raceTimerToken += 1
	local myToken = raceTimerToken

	task.spawn(function()
		task.wait(RACE_DURATION)

		if not raceActive then
			return
		end

		if myToken ~= raceTimerToken then
			return
		end

		finalizeRace()
	end)
end

-- Fires a 3 second countdown on the client 
local function startRaceCountdown(racers)
	for i = 3, 1, -1 do
		for _, player in ipairs(racers) do
			RaceCountdownEvent:FireClient(player, i)
		end
		task.wait(1)
	end

	raceActive = true
	finishDebounce = false

	for _, player in ipairs(racers) do
		freezePlayer(player, false) -- unfreeze after countdown
		RaceCountdownEvent:FireClient(player, "GO", RACE_DURATION)
	end

	startRaceTimer()
end


-- Freezes and teleports players
local function beginMainRace(racers)
	print("beginMainRace called with", #racers, "racers")

	if #racers < MIN_PLAYERS_TO_START then
		print("Not enough players to start")
		return
	end

	activeRacers = racers
	raceStartCount = #racers
	finishedPlayers = {}
	finishOrder = {}
	racerFinishedLookup = {}

	for _, player in ipairs(racers) do
		player:SetAttribute("InRaceQueue", false)
		player:SetAttribute("InRace", true)
		freezePlayer(player, true)
	end

	print("Teleporting racers now")
	teleportRacers(racers)

	task.wait(0.5)

	startRaceCountdown(racers)
end


-- handles server side race invite responses 
RaceInviteResponse.OnServerEvent:Connect(function(player, response)
	if not inviteActive then return end
	if respondedPlayers[player] then return end

	if response == "JOIN" then
		respondedPlayers[player] = true
		joinedPlayers[player] = true
		player:SetAttribute("InRaceQueue", true)
		broadcastQueueCount()
	elseif response == "DECLINE" then
		respondedPlayers[player] = true
	end
end)


-- finish line logic
FinishPart.Touched:Connect(function(hit)
	if not raceActive then return end
	
	-- safety check
	local finisher = getPlayerFromHit(hit)
	if not finisher then return end
	if not isActiveRacer(finisher) then return end
	if racerFinishedLookup[finisher] then return end

	racerFinishedLookup[finisher] = true
	finishedPlayers[finisher] = true
	table.insert(finishOrder, finisher)

	local place = #finishOrder

	if place == 1 then
		RaceResultEvent:FireClient(finisher, "WIN")
	elseif place == 2 then
		RaceResultEvent:FireClient(finisher, "SECOND")
	elseif place == 3 then
		RaceResultEvent:FireClient(finisher, "THIRD")
	end

	local neededPlacements = math.min(3, raceStartCount)

	removeRacerFromTrack(finisher)

	if #finishOrder >= neededPlacements or #activeRacers == 0 then
		finalizeRace()
	end
end)

local function handleRacerLeft(player)
	if not isActiveRacer(player) then return end

	removeRacerFromTrack(player)

	if #activeRacers < 1 then
		finalizeRace()
	end
end

local function connectPlayer(player)
	player.CharacterRemoving:Connect(function()
		handleRacerLeft(player)
	end)
end

for _, player in ipairs(Players:GetPlayers()) do
	connectPlayer(player)
end

Players.PlayerAdded:Connect(connectPlayer)

Players.PlayerRemoving:Connect(function(player)
	joinedPlayers[player] = nil
	respondedPlayers[player] = nil
	player:SetAttribute("InRaceQueue", false)

	handleRacerLeft(player)
end)

-- invite loop. Invites start then race starts if joined > min players.
local function runInvite()
	if inviteActive or raceActive then return end

	resetInviteState()
	inviteActive = true

	for _, player in ipairs(Players:GetPlayers()) do
		RaceInviteOpen:FireClient(player, INVITE_DURATION, MAX_RACERS)
	end

	broadcastQueueCount()

	for timeLeft = INVITE_DURATION - 1, 0, -1 do
		task.wait(1)

		if timeLeft > 0 then
			for _, player in ipairs(Players:GetPlayers()) do
				RaceInviteUpdate:FireClient(player, timeLeft)
			end
		end
	end

	local racers = getJoinedList()
	local enoughPlayers = (#racers >= MIN_PLAYERS_TO_START)

	for _, player in ipairs(Players:GetPlayers()) do
		RaceInviteClose:FireClient(player)
	end

	if not enoughPlayers then
		for _, player in ipairs(racers) do
			NotificationService.Notify(player, "Not enough players!", Color3.fromRGB(255, 80, 80))
		end
	end

	resetInviteState()

	if enoughPlayers then -- starts race
		task.wait(0.35)
		beginMainRace(racers)
	end
end

task.spawn(function() -- runs an invite 15 seconds after the game starts up
	task.wait(15)

	while true do
		runInvite()
		task.wait(INVITE_INTERVAL)
	end
end)
