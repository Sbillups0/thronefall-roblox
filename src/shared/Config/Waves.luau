--!strict
-- Waves[levelId][night] = list of spawn groups. Lane names match Lane_* parts in the level map.
return {
	Meadow = {
		[1] = { { Enemy = "Grunt", Count = 6, Lane = "North", Delay = 0, Interval = 1.5 } },
		[2] = { { Enemy = "Grunt", Count = 8, Lane = "North", Delay = 0, Interval = 1.2 },
		        { Enemy = "Raider", Count = 3, Lane = "East", Delay = 6, Interval = 2 } },
		[3] = { { Enemy = "Grunt", Count = 10, Lane = "North", Delay = 0, Interval = 1 },
		        { Enemy = "Brute", Count = 2, Lane = "East", Delay = 10, Interval = 5 } },
	},
}
