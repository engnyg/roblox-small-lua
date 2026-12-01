-- Blade Ball 自動格檔 + Material Design 3 介面
-- 做法：偵測「目標是自己」的真球，估算命中時間，在命中前呼叫 SwordsController 的 native parry 函式
-- native fn 會自動產生 token 並送出 ParryAttempt:FireServer()，不需手動組裝參數
-- UI：https://github.com/engnyg/Material-Design-3-Roblox-lua-ui
-- 停止：getgenv().AutoParry.Stop() 或在介面按 Unload

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Stats = game:GetService("Stats")

local genv = getgenv()
if genv.AutoParry then
	pcall(genv.AutoParry.Stop)
end

local CONFIG = {
	Enabled = false,
	-- 預估命中前多少秒出手（會再加上 ping 補償）
	BaseLead = 0.12,
	-- 球太遠就不考慮（studs）
	MaxDistance = 250,
	-- 球半徑 + 角色半徑的近似值，用來扣掉距離
	HitRadius = 4,
	-- 出手後的最短間隔（秒），避免連打被冷卻/誤判
	Cooldown = 0.35,
	-- 近距離保底：距離小於此值且球正在逼近就直接出手（0 = 關閉）
	PointBlank = 9,
	-- 是否加上 ping 補償
	PingCompensation = true,
}

local plr = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local ParryButtonPress = Remotes:FindFirstChild("ParryButtonPress")
local ParryAttempt = Remotes:WaitForChild("ParryAttempt")
local BallsFolder = workspace:WaitForChild("Balls")

local lastParry = 0
local parryCount = 0
local onParry -- UI 會設定這個回呼，用來更新計數

local function pingSeconds()
	if not CONFIG.PingCompensation then
		return 0
	end
	local ok, v = pcall(function()
		return Stats.Network.ServerStatsItem["Data Ping"]:GetValue()
	end)
	return ok and (v / 1000) or 0.1
end

-- 取得 SwordsController 綁在 Block.MouseButton1Down 上的 native parry 函式
-- 它內部會自動產生 token 並呼叫 ParryAttempt:FireServer()
local nativeParryFn = nil
local function findNativeParryFn()
	if nativeParryFn then return nativeParryFn end
	local hotbar = plr.PlayerGui:FindFirstChild("Hotbar")
	local block = hotbar and hotbar:FindFirstChild("Block", true)
	if not block or not getconnections then return nil end
	local conns = getconnections(block.MouseButton1Down)
	local fn = conns[1] and conns[1].Function
	if fn then nativeParryFn = fn end
	return fn
end

-- 出手：優先直接叫用 SwordsController 的 parry 函式（自動產生 token）
-- 若取不到 native fn 則退回 firesignal，再退回 BindableEvent
local function doParry()
	local fn = findNativeParryFn()
	if fn then
		pcall(fn)
	else
		local hotbar = plr.PlayerGui:FindFirstChild("Hotbar")
		local block = hotbar and hotbar:FindFirstChild("Block")
		if block and firesignal then
			firesignal(block.MouseButton1Down)
		elseif ParryButtonPress and ParryButtonPress:IsA("BindableEvent") then
			ParryButtonPress:Fire()
		end
	end
	lastParry = os.clock()
	parryCount += 1
	if onParry then
		onParry(parryCount)
	end
end

local function getRealBall()
	for _, b in ipairs(BallsFolder:GetChildren()) do
		if b:GetAttribute("realBall") then
			return b
		end
	end
end

local function ballVelocity(ball)
	local v = ball.AssemblyLinearVelocity
	if v.Magnitude < 1 then
		local z = ball:FindFirstChild("zoomies")
		if z and z:IsA("LinearVelocity") then
			v = z.VectorVelocity
		end
	end
	return v
end

local conn = RunService.Heartbeat:Connect(function()
	if not CONFIG.Enabled then
		return
	end

	local char = plr.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not hrp or char.Parent ~= workspace:FindFirstChild("Alive") then
		return
	end

	local ball = getRealBall()
	if not ball or ball:GetAttribute("target") ~= plr.Name then
		return
	end

	if os.clock() - lastParry < CONFIG.Cooldown then
		return
	end

	local toMe = hrp.Position - ball.Position
	local dist = toMe.Magnitude
	if dist > CONFIG.MaxDistance then
		return
	end

	local closing = ballVelocity(ball):Dot(toMe.Unit) -- 朝我靠近的速度
	if closing <= 1 then
		return
	end

	local timeToHit = math.max(dist - CONFIG.HitRadius, 0) / closing
	local lead = CONFIG.BaseLead + pingSeconds()

	if timeToHit <= lead or (CONFIG.PointBlank > 0 and dist <= CONFIG.PointBlank) then
		doParry()
	end
end)

----------------------------------------------------------------------
-- UI（Material Design 3）
----------------------------------------------------------------------
local MD3 = loadstring(game:HttpGet(
	"https://raw.githubusercontent.com/engnyg/Material-Design-3-Roblox-lua-ui/main/dist/MaterialDesign3.luau"
))()

local Window = MD3:CreateWindow({
	Title = "Auto Parry",
	Subtitle = "Blade Ball",
	Icon = "shield",
	Mode = "Dark",
	ThemeColor = Color3.fromHex("#6750A4"),
	ToggleKey = Enum.KeyCode.RightShift,
	ConfigFolder = "AutoParry",
})

local Main = Window:AddTab({ Title = "Main", Icon = "shield" })

local General = Main:AddSection("General")
local EnableToggle = General:AddToggle({
	Title = "Auto Parry",
	Description = "球鎖定你時，命中前自動格檔",
	Default = CONFIG.Enabled,
	Flag = "Enabled",
	Callback = function(on)
		CONFIG.Enabled = on
	end,
})
General:AddKeybind({
	Title = "Toggle Keybind",
	Description = "快速開關自動格檔",
	Mode = "Press",
	Default = Enum.KeyCode.G,
	Callback = function()
		-- Press 模式：每按一次切換；用 :Set 讓畫面上的開關同步（會觸發上面的 Callback）
		EnableToggle:Set(not EnableToggle:Get())
	end,
})
local CountLabel = General:AddLabel("Parries: 0")
onParry = function(n)
	CountLabel:Set("Parries: " .. n)
end

local Timing = Main:AddSection("Timing")
Timing:AddSlider({
	Title = "Lead Time",
	Description = "預估命中前多少秒出手",
	Min = 0, Max = 0.5, Default = CONFIG.BaseLead, Step = 0.01, Suffix = "s", Flag = "BaseLead",
	Callback = function(v) CONFIG.BaseLead = v end,
})
Timing:AddToggle({
	Title = "Ping Compensation",
	Description = "出手時間加上目前延遲",
	Default = CONFIG.PingCompensation,
	Flag = "PingCompensation",
	Callback = function(on) CONFIG.PingCompensation = on end,
})
Timing:AddSlider({
	Title = "Cooldown",
	Description = "兩次格檔的最短間隔",
	Min = 0.1, Max = 1.5, Default = CONFIG.Cooldown, Step = 0.05, Suffix = "s", Flag = "Cooldown",
	Callback = function(v) CONFIG.Cooldown = v end,
})

local Range = Main:AddSection("Range")
Range:AddSlider({
	Title = "Max Distance",
	Min = 30, Max = 500, Default = CONFIG.MaxDistance, Step = 5, Suffix = " studs", Flag = "MaxDistance",
	Callback = function(v) CONFIG.MaxDistance = v end,
})
Range:AddSlider({
	Title = "Hit Radius",
	Description = "球與角色的半徑近似值",
	Min = 0, Max = 12, Default = CONFIG.HitRadius, Step = 0.5, Suffix = " studs", Flag = "HitRadius",
	Callback = function(v) CONFIG.HitRadius = v end,
})
Range:AddSlider({
	Title = "Point Blank",
	Description = "距離小於此值就直接出手（0 = 關閉）",
	Min = 0, Max = 30, Default = CONFIG.PointBlank, Step = 1, Suffix = " studs", Flag = "PointBlank",
	Callback = function(v) CONFIG.PointBlank = v end,
})

Window:AddSettingsTab()
Window:LoadAutoloadConfig()

local function stop()
	conn:Disconnect()
	onParry = nil
	genv.AutoParry = nil
end

Window.OnUnload:Connect(stop)

genv.AutoParry = {
	Config = CONFIG,
	Window = Window,
	Stop = function()
		stop()
		pcall(function() Window:Destroy() end)
	end,
}

Window:Notify({
	Title = "Auto Parry",
	Content = "RightShift 顯示/隱藏，G 快速開關",
	Icon = "check_circle",
})
