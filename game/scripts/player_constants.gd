extends RefCounted
## Player values in Godot units (metres, seconds). Game units / 100 = metres (level.METRES_PER_UNIT).

const EYE_HEIGHT := 0.72       # code (0x3D0D9-0x3D0E4): eye = object y - [0xDA610] (72), the object at the feet (0x2C75F); was a measured 95 (play 2's first frame fits 72)
const HEIGHT := 0.90           # code (0x4031D): a floor needs 90 units of headroom (the ceiling probe 0x2C55A); was a 1.10 assumed
const DUCK_HEIGHT := 0.45      # code (0x4032D): 45 units with the eye ducked to 35 ([0xDA610] == 0x23)
const HEADROOM_SLACK := 0.02   # port: the body is this much shorter, so an opening of exactly the headroom passes (the code refuses only less)
const RADIUS := 0.16           # code: the body's widest sphere (r 16 of the list 0xED6EA: r 7 / 11 / 16 at 34 / 41 / 65 over the feet); was a 0.20 assumed (the 20 / 40 tests are actor distances, 0x2B502)
const BODY_TOP := 0.81         # code: the spheres reach 81 over the feet; anything higher is only the centre's headroom ray (0x2C55A)
const CEILING_PROBE := 0.62    # code (0x2C571-0x2C5B6): the ceiling probe starts 30 + 32 units over the feet (30 + 90 floating) and runs to 230
const STEP_HEIGHT := 0.32      # code (0x2C5E1, 0xD5BAC = -32.0): the floor probe starts 32 units above the feet (floors caught in the air, the snap); not the walking step (WALL_RAY)
const WALL_RAY := 0.30         # code (0x2C3C6-0x2C454, 0xD5B90 = -30.0): a segment 30 units over the feet from the old spot to the new one; any face it crosses refuses the move (the step is under 30, not 32)
const CLIMB := 0.298           # port: the player's step-up, just under the wall ray (a riser reaching 30 refuses)
const SPHERES := [[0.34, 0.07], [0.41, 0.11], [0.65, 0.16]]   # code (0xED6EA): the body's spheres [height over the feet, radius], tested at the landed spot (0x2C833); the duck never changes them
const FOOT_RADIUS := 0.04      # port: a thin foot under the spheres (feet to 27 up) stands for the code's centre floor probe (0x2C5E1), so the body drops once its centre is off an edge
const FOOT_TOP := 0.27         # port: the foot reaches the lowest sphere's bottom (34 - 7)
const PLAYER_SLOPE_DEG := 74.4 # code: no slope test in the floor probe (0x2C5E1); the r 11 sphere at 41 meets a plane steeper than acos(11/41), and the slide then refuses the move
const CREATURE_STEP := 0.30   # creatures keep the earlier step (their own step rule is 0x45C28)
const STEP_DOWN := 0.25        # assumed: 25-unit threshold in the collision routine (floor snap)
const MAX_SLOPE_DEG := 50.0    # creatures (their own rule 0x45C28, not traced); the player's is PLAYER_SLOPE_DEG
const WALK_SPEED := 2.0        # double the rough ~100 units/s measured at Speed 55
const TURN_SPEED := 2.1        # assumed: radians/s for the turn keys (about 120 degrees/s)
const GRAVITY := 3.92          # code: 392 units/s^2 (0x3FA97)
const MAX_FALL := 10.0         # code: 1000 units/s
const FOV_V_DEG := 53.13       # code: focal = screen height at 4:3 -> 53.1 deg vertical, 67.4 horizontal
const USE_RANGE := 1.92        # code: using an object needs it within 192 units (0x4D153)
