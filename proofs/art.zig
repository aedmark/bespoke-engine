//! Presentation for the proofs of concept: backdrops, prop art, actor tokens, walkway styles,
//! and footer hints (P32-02b, D-039).
//!
//! This drawing code lived inside the engine's `render_frame` until P32-02b. It is proof
//! content, so it lives here and reaches the window only through the engine's `Theme` hook:
//! each proof calls `window.set_theme(&art.theme)`. The engine knows none of these scenes,
//! props, or characters.
//!
//! One theme serves all nine proofs because the art was written as one chain that picks a
//! scene by name and a prop or token by its name. Splitting it per proof is possible and not
//! required by the boundary. `proofs/golden/render.txt` pins every scene's pixels.
const std = @import("std");
const bespoke = @import("bespoke");
const music = @import("music.zig");
const r = bespoke.display.renderer;

/// Theme hooks draw on the shared canvas (P36-04, D-097), so the browser draws this art too.
const Canvas = r.Canvas;
const RenderFrame = bespoke.RenderFrame;
const ACTOR_SCREEN_RADIUS = r.ACTOR_SCREEN_RADIUS;
const Color = r.Color;
const TextLabel = r.TextLabel;
const world_to_screen = r.world_to_screen;
const Point = r.Point;
const to_layout = r.to_layout;
const LabelPriority = r.LabelPriority;

/// Colours of the proof scenes, props, and characters.
const Palette = struct {
    const cheese_color = Color{ .r = 250, .g = 204, .b = 21 }; // Gold
    const tavern_bg = Color{ .r = 22, .g = 18, .b = 16 };
    const tavern_room = Color{ .r = 38, .g = 28, .b = 24 };
    const cellar_room = Color{ .r = 24, .g = 30, .b = 41 };
    const cellar_border = Color{ .r = 45, .g = 55, .b = 72 };
    const cat_color = Color{ .r = 234, .g = 88, .b = 12 }; // Orange
    const guard_color = Color{ .r = 37, .g = 99, .b = 235 }; // Steel Blue
    const bard_color = Color{ .r = 147, .g = 51, .b = 234 }; // Purple
    // Pip-Spitting Green Colors (P10-03, D-012, P35-03)
    const judge_feather = Color{ .r = 250, .g = 204, .b = 21 }; // Gold
    // Brackwater Barbs player (P35-02)
    const tamsin_coat = Color{ .r = 15, .g = 118, .b = 110 }; // Sea green
    const tamsin_hair = Color{ .r = 41, .g = 37, .b = 36 }; // Dark brown
    const organiser_coat = Color{ .r = 185, .g = 28, .b = 28 }; // Velvet Red
    const onlookers_color = Color{ .r = 120, .g = 80, .b = 140 }; // Purple Crowd
    const flag_color = Color{ .r = 239, .g = 68, .b = 68 }; // Red flag
    const flag_tampered = Color{ .r = 245, .g = 158, .b = 11 }; // Gold flag
    const wind_color = Color{ .r = 56, .g = 189, .b = 248 }; // Sky Blue
    const spit_color = Color{ .r = 34, .g = 197, .b = 94 }; // Lime Spit
    const grass_green = Color{ .r = 30, .g = 68, .b = 38 };
    const sand_color = Color{ .r = 180, .g = 160, .b = 110 };
    const ocean_blue = Color{ .r = 14, .g = 70, .b = 110 };
    const sky_dusk = Color{ .r = 16, .g = 24, .b = 48 };
    // The Borrowed Beard Colors (P14-02, D-016, P35-04)
    const beard_grey = Color{ .r = 170, .g = 170, .b = 175 }; // Borrowed grey dog fur
    const rook_coat = Color{ .r = 40, .g = 50, .b = 85 }; // Captain's navy coat
    const purser_vest = Color{ .r = 190, .g = 45, .b = 60 }; // Purser's crimson waistcoat
    const purser_hair = Color{ .r = 180, .g = 70, .b = 30 }; // Auburn hair
    const bramble_coat = Color{ .r = 88, .g = 86, .b = 92 }; // Shaggy dark grey dog
    const bramble_ear = Color{ .r = 60, .g = 56, .b = 60 }; // Darker ears
    const bramble_muzzle = Color{ .r = 205, .g = 200, .b = 190 }; // Pale muzzle
    const bramble_nose = Color{ .r = 30, .g = 25, .b = 25 }; // Black nose
    const hotel_wallpaper = Color{ .r = 95, .g = 25, .b = 32 }; // Burgundy damask
    const hotel_wainscot = Color{ .r = 45, .g = 22, .b = 15 }; // Dark polished mahogany
    const hotel_door = Color{ .r = 65, .g = 35, .b = 20 }; // Inn room door
    const garden_sky = Color{ .r = 140, .g = 185, .b = 225 }; // Harbour sky
    const garden_grass = Color{ .r = 55, .g = 115, .b = 50 }; // Yard grass
    const garden_fence = Color{ .r = 150, .g = 95, .b = 50 }; // Net-loft fence and gate
    const rental_wall = Color{ .r = 75, .g = 65, .b = 55 }; // Whitewashed plaster
    const rental_counter = Color{ .r = 160, .g = 100, .b = 45 }; // Pine shop counter
    const boat_red = Color{ .r = 220, .g = 38, .b = 38 }; // Packet boat's red hull
    // The Donkey of Lamp Point (P20-02, D-023, P35-05)
    const donkey_coat = Color{ .r = 130, .g = 120, .b = 110 }; // Dusty grey-brown coat
    const donkey_ears = Color{ .r = 70, .g = 60, .b = 55 }; // Dark-tipped long ears
    const donkey_halter = Color{ .r = 180, .g = 40, .b = 40 }; // Red rope halter
    const point_sky = Color{ .r = 120, .g = 145, .b = 170 }; // Overcast sea sky
    const point_sea = Color{ .r = 52, .g = 92, .b = 120 }; // Grey-green swell beyond the cliff
    const point_turf = Color{ .r = 72, .g = 118, .b = 64 }; // Salt-burnt headland turf
    const lighthouse_stone = Color{ .r = 150, .g = 144, .b = 134 }; // Weathered whitewash
    const cellar_wall = Color{ .r = 35, .g = 32, .b = 30 }; // Damp cellar stone
    const chart_ink = Color{ .r = 195, .g = 30, .b = 30 }; // Reef marks on the wreckers' chart
    const rope_color = Color{ .r = 205, .g = 175, .b = 125 }; // Hemp tether rope
    // Three Tides Colors (P21-03, D-025)
    const flock_blue = Color{ .r = 37, .g = 99, .b = 235 }; // The flock's banner
    const gull_white = Color{ .r = 241, .g = 245, .b = 249 }; // Gulls and their mark
    const ossie_cap = Color{ .r = 185, .g = 28, .b = 28 }; // Knitted cap
    const ossie_jersey = Color{ .r = 30, .g = 58, .b = 138 }; // Striped deckhand's jersey
    const nell_shirt = Color{ .r = 21, .g = 128, .b = 61 }; // Green shirtwaist
    const juno_hair = Color{ .r = 194, .g = 65, .b = 12 }; // Red hair
    const juno_coat = Color{ .r = 202, .g = 138, .b = 4 }; // Oilskin coat
    const gale_coat = Color{ .r = 68, .g = 52, .b = 40 }; // Tarred coat
    const fenn_dress = Color{ .r = 30, .g = 30, .b = 36 }; // Widow's weeds
    const charter_timber = Color{ .r = 92, .g = 64, .b = 51 }; // The charter house frame
    const charter_brick = Color{ .r = 160, .g = 82, .b = 45 }; // Its hearth
    const boarding_wallpaper = Color{ .r = 22, .g = 78, .b = 62 }; // Brine's front hall
    const roost_slate = Color{ .r = 51, .g = 65, .b = 85 }; // Roofs of drowned Brackwater
    // The Copper Weathercock: the branch glow and the echo's oilskins (P31-01..P31-03, D-027, P35-07)
    const branch_glow = Color{ .r = 56, .g = 189, .b = 248, .a = 180 }; // Translucent sea-green branch glow
    const branch_core = Color{ .r = 224, .g = 242, .b = 254, .a = 230 }; // Bright white-blue conduit core
    const ashe_oilskin = Color{ .r = 148, .g = 163, .b = 184 }; // Wet oilskins
};


/// The Castle Fire Escape gallery grid (`proofs/grid_puzzle.zig`): one row of cells. The proof's
/// layout test fails if its script declares a different grid.
pub const GALLERY_CELLS: u16 = 6;
pub const GALLERY_CELL_SIZE: u32 = 8;

pub const theme = r.Theme{
    .backdrop = backdrop,
    .prop = prop,
    .actor = actor,
    .walkway = walkway,
    .shows_walkways = shows_walkways,
    .footer = footer,
    .soundtrack = &soundtrack,
    .hud = hud,
    .overlay = overlay,
    .thumbnails = &thumbnails,
};

/// The shared theme with one proof's key bindings added (P32-02c). Call at container level so
/// the result is a constant the window can borrow.
pub fn with_keys(comptime keys: []const r.KeyBinding) r.Theme {
    var t = theme;
    t.keys = keys;
    return t;
}

/// Which proof scene a frame shows, chosen by scene name and, when a host sets none, by the
/// marks and cast present.
const Scene = struct {

    is_bell_base_scene: bool = false,
    is_gallery_scene: bool = false,
    is_long_gallery_scene: bool = false,
    is_locked_studio_scene: bool = false,
    is_word_foundry_scene: bool = false,
    is_cinder_table_scene: bool = false,
    is_saltmarket_scene: bool = false,
    is_grog_scene: bool = false,
    is_observatory_scene: bool = false,
    is_greyhold_store_scene: bool = false,
    is_greyhold_gate_scene: bool = false,
    is_bell_belfry_scene: bool = false,
    is_office_scene: bool = false,
    is_weathercock_attic_scene: bool = false,
    is_weathercock_customs_scene: bool = false,
    is_weathercock_hill_scene: bool = false,
    is_tides_future_scene: bool = false,
    is_tides_past_scene: bool = false,
    is_tides_present_scene: bool = false,
    is_yard_scene: bool = false,
    is_lamp_point_scene: bool = false,
    is_tidewalk_scene: bool = false,
    is_inn_scene: bool = false,
    is_fencing_yard_scene: bool = false,
    is_lantern_scene: bool = false,
    is_spitting_scene: bool = false,
    is_tavern_scene: bool = false,
    is_wreckers_cellar_scene: bool = false,
    is_village_scene: bool = false,
    is_wine_cellar_scene: bool = false,
};

/// A Tide Well head (P35-06): a stone ring with a windlass and Doctor Brine's brass pump, centred
/// on `x` with its rim at `y`. All three eras draw the same well, in their own stone.
fn draw_tide_well(w: *Canvas, x: i32, y: i32, stone: Color) void {
    w.fill_rect(x - 36, y, 72, 40, stone);
    w.draw_rect_outline(x - 36, y, 72, 40, Color{ .r = 60, .g = 56, .b = 50 });
    w.fill_rect(x - 30, y - 6, 60, 8, Color{ .r = 20, .g = 24, .b = 30 });
    w.fill_rect(x - 32, y - 50, 5, 50, Color{ .r = 100, .g = 65, .b = 35 });
    w.fill_rect(x + 27, y - 50, 5, 50, Color{ .r = 100, .g = 65, .b = 35 });
    w.fill_rect(x - 32, y - 52, 64, 5, Color{ .r = 100, .g = 65, .b = 35 });
    w.draw_line(x, y - 47, x, y - 10, Color{ .r = 205, .g = 175, .b = 125 });
    w.fill_rect(x + 34, y + 6, 10, 26, Color{ .r = 200, .g = 160, .b = 60 });
    w.fill_circle(x + 39, y + 6, 6, Color{ .r = 250, .g = 204, .b = 21 });
}

/// The flock's mark (P35-06): a white gull in flight, wings out from `x, y`.
fn draw_gull_mark(w: *Canvas, x: i32, y: i32) void {
    w.draw_line(x - 14, y - 4, x, y + 2, Palette.gull_white);
    w.draw_line(x, y + 2, x + 14, y - 4, Palette.gull_white);
    w.draw_line(x - 14, y - 3, x, y + 3, Palette.gull_white);
    w.draw_line(x, y + 3, x + 14, y - 3, Palette.gull_white);
}

/// The Well of Three Tides' props (P35-06), drawn where their hotspots are, so what a player
/// clicks is what they see. Returns false for a prop it does not draw.
fn tides_prop(w: *Canvas, frame: *const RenderFrame, name: []const u8, pt: Point) bool {
    const starts = std.mem.startsWith;
    if (starts(u8, name, "TideWell")) {
        draw_tide_well(w, pt.x, pt.y, Color{ .r = 140, .g = 130, .b = 115 });
        if (std.mem.endsWith(u8, name, "1712") and status_of(frame).tides_well_charged) {
            w.draw_text("[CHARGED]", pt.x - 26, pt.y - 66, 1, Color.status_running);
        }
    } else if (starts(u8, name, "CornerstoneBox")) {
        w.fill_rect(pt.x - 16, pt.y - 12, 32, 24, Color{ .r = 170, .g = 160, .b = 145 });
        w.draw_rect_outline(pt.x - 16, pt.y - 12, 32, 24, Color{ .r = 90, .g = 85, .b = 75 });
        w.fill_rect(pt.x - 6, pt.y - 4, 12, 8, Color{ .r = 180, .g = 140, .b = 60 });
    } else if (std.mem.eql(u8, name, "OrangeTree") or std.mem.eql(u8, name, "GiantOrangeTree")) {
        const giant = name.len > "OrangeTree".len;
        if (status_of(frame).tides_tree_felled) {
            // Felled in 1712: a stump then, and nothing at all by 2112.
            if (giant) return true;
            w.fill_rect(pt.x - 8, pt.y - 4, 16, 14, Color{ .r = 120, .g = 75, .b = 35 });
            w.fill_circle(pt.x, pt.y - 4, 8, Color{ .r = 160, .g = 105, .b = 55 });
            return true;
        }
        const radius: i32 = if (giant) 34 else 20;
        w.fill_rect(pt.x - 4, pt.y - radius, 8, radius + 12, Color{ .r = 100, .g = 60, .b = 25 });
        w.fill_circle(pt.x, pt.y - radius - 6, radius, Color{ .r = 22, .g = 101, .b = 52 });
        w.fill_circle(pt.x - @divTrunc(radius, 2), pt.y - radius - 10, 4, Color{ .r = 249, .g = 115, .b = 22 });
        w.fill_circle(pt.x + @divTrunc(radius, 2), pt.y - radius - 2, 4, Color{ .r = 249, .g = 115, .b = 22 });
        w.fill_circle(pt.x, pt.y - radius + 4, 4, Color{ .r = 249, .g = 115, .b = 22 });
    } else if (std.mem.eql(u8, name, "RedLeadPaint")) {
        w.fill_rect(pt.x - 9, pt.y - 10, 18, 20, Color{ .r = 120, .g = 120, .b = 125 });
        w.fill_rect(pt.x - 9, pt.y - 10, 18, 5, Color{ .r = 200, .g = 50, .b = 30 });
    } else if (std.mem.eql(u8, name, "PortBottle")) {
        w.fill_rect(pt.x - 5, pt.y - 8, 10, 20, Color{ .r = 90, .g = 20, .b = 40 });
        w.fill_rect(pt.x - 2, pt.y - 16, 4, 8, Color{ .r = 90, .g = 20, .b = 40 });
    } else if (std.mem.eql(u8, name, "GullHandbillProp") or std.mem.eql(u8, name, "GullBannerProp")) {
        w.fill_rect(pt.x - 14, pt.y - 18, 28, 36, Palette.flock_blue);
        w.draw_rect_outline(pt.x - 14, pt.y - 18, 28, 36, Palette.gull_white);
        draw_gull_mark(w, pt.x, pt.y - 4);
    } else if (std.mem.eql(u8, name, "StormTerminal")) {
        w.fill_rect(pt.x - 3, pt.y - 20, 6, 32, Color{ .r = 200, .g = 160, .b = 60 });
        w.fill_circle(pt.x, pt.y - 22, 6, Color{ .r = 250, .g = 204, .b = 21 });
    } else return false;
    return true;
}

fn detect(frame: *const RenderFrame) Scene {
    var sc = Scene{};
    // Detect active scene theme (P12-03, P14-02, P20-02, P21-03, D-014, D-016, D-023, D-025)
    const cur_scene = frame.get_current_scene();

    if (cur_scene.len > 0) {
        // Checked first: "Bell Tower" scenes must not fall through to substring themes below.
        if (std.mem.eql(u8, cur_scene, "Long Gallery")) {
            sc.is_long_gallery_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Locked Studio")) {
            sc.is_locked_studio_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "TheWordFoundry")) {
            sc.is_word_foundry_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "TheCinderTable")) {
            sc.is_cinder_table_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Saltmarket")) {
            sc.is_saltmarket_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Saltglass Stockade")) {
            sc.is_grog_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Greyhold Store")) {
            sc.is_greyhold_store_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Greyhold Gate")) {
            sc.is_greyhold_gate_scene = true;
        } else if (std.mem.indexOf(u8, cur_scene, "Hollin Keep") != null) {
            sc.is_gallery_scene = true;
        } else if (std.mem.indexOf(u8, cur_scene, "Larkspur") != null) {
            sc.is_observatory_scene = true;
        } else if (std.mem.indexOf(u8, cur_scene, "Bell Tower") != null) {
            if (std.mem.indexOf(u8, cur_scene, "Belfry") != null) {
                sc.is_bell_belfry_scene = true;
            } else {
                sc.is_bell_base_scene = true;
            }
        } else if (std.mem.eql(u8, cur_scene, "Charter Yard")) {
            sc.is_tides_past_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Brine's Boarding House")) {
            sc.is_tides_present_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Gull Roost")) {
            sc.is_tides_future_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Wren's Attic")) {
            sc.is_weathercock_attic_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "The Customs House")) {
            sc.is_weathercock_customs_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Beacon Hill")) {
            sc.is_weathercock_hill_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Lamp Point")) {
            sc.is_lamp_point_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Wreckers Cellar")) {
            // Before the wine cellar's "Cellar" match below.
            sc.is_wreckers_cellar_scene = true;
        } else if (std.mem.indexOf(u8, cur_scene, "Village") != null or
            std.mem.indexOf(u8, cur_scene, "Living") != null)
        {
            sc.is_village_scene = true;
        } else if (std.mem.indexOf(u8, cur_scene, "Tidewalk") != null) {
            sc.is_tidewalk_scene = true;
        } else if (std.mem.indexOf(u8, cur_scene, "Fencing Yard") != null) {
            sc.is_fencing_yard_scene = true;
        } else if (std.mem.indexOf(u8, cur_scene, "Drowned Lantern") != null) {
            sc.is_lantern_scene = true;
        } else if (std.mem.indexOf(u8, cur_scene, "Spit") != null or
            std.mem.indexOf(u8, cur_scene, "Pip") != null)
        {
            sc.is_spitting_scene = true;
        } else if (std.mem.indexOf(u8, cur_scene, "Cellar") != null) {
            sc.is_wine_cellar_scene = true;
        } else if (std.mem.indexOf(u8, cur_scene, "Tavern") != null or
                   std.mem.indexOf(u8, cur_scene, "Common") != null)
        {
            sc.is_tavern_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Net Loft Yard") or
                   std.mem.indexOf(u8, cur_scene, "Garden") != null or
                   std.mem.indexOf(u8, cur_scene, "Courtyard") != null)
        {
            sc.is_yard_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Inn Landing") or
                   std.mem.indexOf(u8, cur_scene, "Corridor") != null)
        {
            sc.is_inn_scene = true;
        } else if (std.mem.eql(u8, cur_scene, "Harbour Office") or
                   std.mem.indexOf(u8, cur_scene, "Shop") != null)
        {
            sc.is_office_scene = true;
        } else if (std.mem.indexOf(u8, cur_scene, "Hotel") != null) {
            sc.is_inn_scene = true;
        }
    }

    // Fallback detection if current_scene wasn't explicitly set
    if (!sc.is_bell_base_scene and !sc.is_bell_belfry_scene and !sc.is_gallery_scene and
        !sc.is_long_gallery_scene and !sc.is_locked_studio_scene and !sc.is_word_foundry_scene and !sc.is_cinder_table_scene and
        !sc.is_observatory_scene and
        !sc.is_greyhold_store_scene and !sc.is_greyhold_gate_scene and
        !sc.is_tides_past_scene and !sc.is_tides_present_scene and !sc.is_tides_future_scene and
        !sc.is_lamp_point_scene and !sc.is_wreckers_cellar_scene and
        !sc.is_spitting_scene and !sc.is_wine_cellar_scene and !sc.is_tavern_scene and
        !sc.is_inn_scene and !sc.is_yard_scene and !sc.is_office_scene and
        !sc.is_tidewalk_scene and !sc.is_fencing_yard_scene and !sc.is_lantern_scene and !sc.is_village_scene and
        !sc.is_weathercock_attic_scene and !sc.is_weathercock_customs_scene and !sc.is_weathercock_hill_scene)
    {
        for (frame.waypoints[0..frame.waypoint_count]) |wp| {
            if (std.mem.indexOf(u8, wp.get_name(), "WellMark1712") != null or
                std.mem.indexOf(u8, wp.get_name(), "OrchardLawn") != null)
            {
                sc.is_tides_past_scene = true;
                break;
            } else if (std.mem.indexOf(u8, wp.get_name(), "WellMark1912") != null or
                std.mem.indexOf(u8, wp.get_name(), "FrontDesk") != null)
            {
                sc.is_tides_present_scene = true;
                break;
            } else if (std.mem.indexOf(u8, wp.get_name(), "WellMark2112") != null or
                std.mem.indexOf(u8, wp.get_name(), "Checkpoint") != null or
                std.mem.indexOf(u8, wp.get_name(), "TreeBranch2112") != null)
            {
                sc.is_tides_future_scene = true;
                break;
            } else if (std.mem.eql(u8, wp.get_name(), "CotMark") or
                std.mem.eql(u8, wp.get_name(), "AtticStairs"))
            {
                sc.is_weathercock_attic_scene = true;
                break;
            } else if (std.mem.eql(u8, wp.get_name(), "LedgerMark") or
                std.mem.eql(u8, wp.get_name(), "SluiceMark"))
            {
                sc.is_weathercock_customs_scene = true;
                break;
            } else if (std.mem.eql(u8, wp.get_name(), "HillCrest") or
                std.mem.eql(u8, wp.get_name(), "WhirlMark"))
            {
                sc.is_weathercock_hill_scene = true;
                break;
            } else if (std.mem.indexOf(u8, wp.get_name(), "TetherCenter") != null or
                std.mem.indexOf(u8, wp.get_name(), "HatchMark") != null or
                std.mem.indexOf(u8, wp.get_name(), "PointPath") != null or
                std.mem.indexOf(u8, wp.get_name(), "AnchorMark") != null)
            {
                sc.is_lamp_point_scene = true;
                break;
            } else if (std.mem.indexOf(u8, wp.get_name(), "CellarSteps") != null or
                       std.mem.indexOf(u8, wp.get_name(), "ChestMark") != null)
            {
                sc.is_wreckers_cellar_scene = true;
                break;
            } else if (std.mem.indexOf(u8, wp.get_name(), "TownSquare") != null or
                std.mem.indexOf(u8, wp.get_name(), "SheriffsPost") != null or
                std.mem.indexOf(u8, wp.get_name(), "Bakery") != null)
            {
                sc.is_village_scene = true;
                break;
            } else if (std.mem.indexOf(u8, wp.get_name(), "Tidewalk") != null) {
                sc.is_tidewalk_scene = true;
                break;
            } else if (std.mem.indexOf(u8, wp.get_name(), "YardGate") != null or
                std.mem.indexOf(u8, wp.get_name(), "YardCircle") != null)
            {
                sc.is_fencing_yard_scene = true;
                break;
            } else if (std.mem.indexOf(u8, wp.get_name(), "LanternDoor") != null) {
                sc.is_lantern_scene = true;
                break;
            } else if (std.mem.indexOf(u8, wp.get_name(), "Starting Line") != null or
                std.mem.indexOf(u8, wp.get_name(), "Offstage") != null)
            {
                sc.is_spitting_scene = true;
                break;
            } else if (std.mem.indexOf(u8, wp.get_name(), "GateMark") != null or
                       std.mem.indexOf(u8, wp.get_name(), "DogBed") != null or
                       std.mem.indexOf(u8, wp.get_name(), "YardPath") != null)
            {
                sc.is_yard_scene = true;
                break;
            } else if (std.mem.eql(u8, wp.get_name(), "Room4") or
                       std.mem.eql(u8, wp.get_name(), "Room7") or
                       std.mem.eql(u8, wp.get_name(), "Stairs"))
            {
                sc.is_inn_scene = true;
                break;
            } else if (std.mem.indexOf(u8, wp.get_name(), "Counter") != null or
                       std.mem.eql(u8, wp.get_name(), "Quay") or
                       std.mem.eql(u8, wp.get_name(), "OfficeDoor"))
            {
                sc.is_office_scene = true;
                break;
            }
        }
        if (!sc.is_tides_past_scene and !sc.is_tides_present_scene and !sc.is_tides_future_scene and
            !sc.is_lamp_point_scene and !sc.is_wreckers_cellar_scene and
            !sc.is_spitting_scene and !sc.is_inn_scene and !sc.is_yard_scene and !sc.is_office_scene and
            !sc.is_tidewalk_scene and !sc.is_fencing_yard_scene and !sc.is_lantern_scene and
            !sc.is_weathercock_attic_scene and !sc.is_weathercock_customs_scene and !sc.is_weathercock_hill_scene)
        {
            for (frame.entities[0..frame.entity_count]) |e| {
                const ename = e.get_name();
                if (std.mem.eql(u8, ename, "PilotAshe")) {
                    sc.is_weathercock_attic_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "HesterQuill")) {
                    sc.is_weathercock_hill_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "Ossie") or std.mem.eql(u8, ename, "WidowFenn") or std.mem.eql(u8, ename, "FounderGale")) {
                    sc.is_tides_past_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "Nell") or std.mem.eql(u8, ename, "DoctorBrine")) {
                    sc.is_tides_present_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "Juno") or std.mem.eql(u8, ename, "AdmiralSquall")) {
                    sc.is_tides_future_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "Cudgel")) {
                    sc.is_lamp_point_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "BosunPike") or std.mem.eql(u8, ename, "OldGannet") or
                    std.mem.eql(u8, ename, "DoryQuill"))
                {
                    sc.is_tidewalk_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "Vell")) {
                    sc.is_fencing_yard_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "Barkeep") or std.mem.eql(u8, ename, "Citizen")) {
                    sc.is_lantern_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "JudgeMarrow") or
                           std.mem.eql(u8, ename, "Fairgoers"))
                {
                    sc.is_spitting_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "Bramble")) {
                    sc.is_yard_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "PurserWick")) {
                    sc.is_office_scene = true;
                    break;
                } else if (std.mem.eql(u8, ename, "CaptainRook")) {
                    sc.is_inn_scene = true;
                    break;
                }
            }
        }
        if (!sc.is_lamp_point_scene and !sc.is_wreckers_cellar_scene and
            !sc.is_spitting_scene and !sc.is_inn_scene and !sc.is_yard_scene and !sc.is_office_scene)
        {
            for (frame.hotspots[0..frame.hotspot_count]) |hs| {
                if (std.mem.indexOf(u8, hs.get_name(), "Old Anchor") != null or
                    std.mem.indexOf(u8, hs.get_name(), "Mooring Post") != null)
                {
                    sc.is_lamp_point_scene = true;
                    break;
                } else if (std.mem.indexOf(u8, hs.get_name(), "Wreckers Chart") != null or
                           std.mem.indexOf(u8, hs.get_name(), "Sea Chest") != null)
                {
                    sc.is_wreckers_cellar_scene = true;
                    break;
                } else if (std.mem.indexOf(u8, hs.get_name(), "Peg") != null or
                           std.mem.indexOf(u8, hs.get_name(), "Flag") != null)
                {
                    sc.is_spitting_scene = true;
                    break;
                } else if (std.mem.indexOf(u8, hs.get_name(), "Gate Gap") != null or
                           std.mem.indexOf(u8, hs.get_name(), "Rain Barrel") != null)
                {
                    sc.is_yard_scene = true;
                    break;
                } else if (std.mem.indexOf(u8, hs.get_name(), "Packet Boat") != null or
                           std.mem.indexOf(u8, hs.get_name(), "Berth") != null)
                {
                    sc.is_office_scene = true;
                    break;
                } else if (std.mem.indexOf(u8, hs.get_name(), "Door") != null or
                           std.mem.indexOf(u8, hs.get_name(), "Washstand") != null)
                {
                    sc.is_inn_scene = true;
                    break;
                }
            }
        }
    }

    return sc;
}

fn backdrop(w: *Canvas, frame: *const RenderFrame) bool {
    const sc = detect(frame);
    if (sc.is_long_gallery_scene) {
        render_long_gallery(w, frame);
    } else if (sc.is_locked_studio_scene) {
        render_locked_studio(w, frame);
    } else if (sc.is_word_foundry_scene) {
        render_word_foundry(w, frame);
    } else if (sc.is_cinder_table_scene) {
        render_cinder_table(w, frame);
    } else if (sc.is_gallery_scene) {
        render_gallery(w, frame);
    } else if (sc.is_observatory_scene) {
        render_observatory(w);
    } else if (sc.is_greyhold_store_scene or sc.is_greyhold_gate_scene) {
        render_greyhold(w, sc.is_greyhold_gate_scene);
    } else if (sc.is_bell_base_scene or sc.is_bell_belfry_scene) {
        render_bell_tower(w, frame, sc.is_bell_belfry_scene);
    } else if (sc.is_spitting_scene) {
        // Sky
        w.fill_rect(0, 0, w.width, w.height, Palette.sky_dusk);

        // Grassy Contest Field & Ocean
        const field_x: i32 = 40;
        const field_y: i32 = 110;
        const field_w: i32 = w.width - 80;
        const field_h: i32 = 320;

        // Green grass field
        w.fill_rect(field_x, field_y, field_w - 180, field_h, Palette.grass_green);
        w.draw_rect_outline(field_x, field_y, field_w - 180, field_h, Color{ .r = 45, .g = 95, .b = 55 });

        // Harbour water beyond the Harbour Wall
        const ocean_x = field_x + field_w - 180;
        w.fill_rect(ocean_x, field_y, 180, field_h, Palette.ocean_blue);
        w.draw_rect_outline(ocean_x, field_y, 180, field_h, Color{ .r = 56, .g = 189, .b = 248 });
        // Sandy shoreline edge
        w.fill_rect(ocean_x - 12, field_y, 12, field_h, Palette.sand_color);

        // Ocean label
        w.draw_text("HARBOUR", ocean_x + 16, field_y + 16, 2, Color{ .r = 56, .g = 189, .b = 248 });
        w.draw_text("(HARBOUR WALL)", ocean_x + 16, field_y + 36, 1, Color.white);

        // Field Title Header
        w.draw_text("HARVEST FAIR - PIP-SPITTING GREEN", field_x + 16, field_y + 16, 2, Color{ .r = 251, .g = 191, .b = 36 });

        // Ground distance track lines
        // Starting Line at x=200 (world_x = 0)
        w.draw_line(200, field_y + 60, 200, field_y + field_h - 20, Color.white);
        w.draw_text("CHALK LINE", 165, field_y + field_h - 16, 1, Color.white);

        // 3rd Place Line at x=340 (world_x = 10)
        w.draw_line(340, field_y + 70, 340, field_y + field_h - 30, Color.hud_subtext);
        w.draw_text("3RD PLACE", 315, field_y + field_h - 26, 1, Color.hud_subtext);

        // 2nd Place Line at x=508 (world_x = 22, where the Pegs stand)
        w.draw_line(508, field_y + 70, 508, field_y + field_h - 30, Color{ .r = 245, .g = 158, .b = 11 });
        w.draw_text("2ND PLACE", 483, field_y + field_h - 26, 1, Color{ .r = 245, .g = 158, .b = 11 });

        // 1st Place Champion Line at x=676 (world_x = 34)
        w.draw_line(676, field_y + 60, 676, field_y + field_h - 20, Color{ .r = 250, .g = 204, .b = 21 });
        w.draw_text("CHAMPION LINE (1ST PLACE)", 600, field_y + field_h - 16, 1, Color{ .r = 250, .g = 204, .b = 21 });

        // Wind Indicator
        if (status_of(frame).wind_blowing) {
            w.draw_text(">>> SEA BREEZE: TAILWIND TOWARD THE PEGS! >>>", field_x + 16, field_y + 44, 2, Palette.wind_color);
            w.draw_line(260, field_y + 140, 680, field_y + 140, Palette.wind_color);
            w.draw_line(280, field_y + 190, 710, field_y + 190, Palette.wind_color);
            w.draw_line(250, field_y + 240, 690, field_y + 240, Palette.wind_color);
        } else {
            w.draw_text("WIND: CALM (Wait for the sea breeze)", field_x + 16, field_y + 44, 2, Color.hud_subtext);
        }
    } else if (sc.is_wine_cellar_scene) {
        // Subterranean Stone Vault Theme (P12-03, D-014)
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 15, .g = 18, .b = 26 });

        const cellar_x: i32 = 40;
        const cellar_y: i32 = 110;
        const cellar_w: i32 = w.width - 80;
        const cellar_h: i32 = 320;

        // Vault chamber floor and stone wall
        w.fill_rect(cellar_x, cellar_y, cellar_w, cellar_h, Palette.cellar_room);
        w.draw_rect_outline(cellar_x, cellar_y, cellar_w, cellar_h, Palette.cellar_border);

        // Archway stone pillars on left and right borders
        w.fill_rect(cellar_x, cellar_y, 48, cellar_h, Color{ .r = 25, .g = 32, .b = 48 });
        w.draw_rect_outline(cellar_x, cellar_y, 48, cellar_h, Color{ .r = 45, .g = 55, .b = 75 });
        w.fill_rect(cellar_x + cellar_w - 48, cellar_y, 48, cellar_h, Color{ .r = 25, .g = 32, .b = 48 });
        w.draw_rect_outline(cellar_x + cellar_w - 48, cellar_y, 48, cellar_h, Color{ .r = 45, .g = 55, .b = 75 });

        // Stone flagstone grid lines across floor
        var row_y = cellar_y + 80;
        while (row_y < cellar_y + cellar_h) : (row_y += 60) {
            w.draw_line(cellar_x + 48, row_y, cellar_x + cellar_w - 48, row_y, Color{ .r = 35, .g = 42, .b = 58 });
        }

        // Cellar Vault Title Header
        w.draw_text("WINE CELLAR - SUBTERRANEAN VAULT", cellar_x + 60, cellar_y + 16, 2, Color{ .r = 192, .g = 132, .b = 252 });
        w.draw_text("(COOL, DAMP AIR WITH OAK & MUSTY BOUQUET)", cellar_x + 60, cellar_y + 36, 1, Color.hud_subtext);

        // Cellar torchlight sconces on stone pillars
        w.fill_circle(cellar_x + 24, cellar_y + 60, 6, Color{ .r = 245, .g = 158, .b = 11 });
        w.fill_circle(cellar_x + 24, cellar_y + 58, 3, Color{ .r = 254, .g = 240, .b = 138 });
        w.fill_circle(cellar_x + cellar_w - 24, cellar_y + 60, 6, Color{ .r = 245, .g = 158, .b = 11 });
        w.fill_circle(cellar_x + cellar_w - 24, cellar_y + 58, 3, Color{ .r = 254, .g = 240, .b = 138 });
    } else if (sc.is_tavern_scene) {
        // Dedicated Warm Wooden Tavern Common Room Theme (P12-03, D-014)
        w.fill_rect(0, 0, w.width, w.height, Palette.tavern_bg);

        const tavern_x: i32 = 40;
        const tavern_y: i32 = 110;
        const tavern_w: i32 = w.width - 80;
        const tavern_h: i32 = 320;

        w.fill_rect(tavern_x, tavern_y, tavern_w, tavern_h, Palette.tavern_room);
        w.draw_rect_outline(tavern_x, tavern_y, tavern_w, tavern_h, Color.panel_border);

        // Timber ceiling beams
        w.fill_rect(tavern_x, tavern_y + 50, tavern_w, 8, Color{ .r = 30, .g = 20, .b = 15 });
        w.fill_rect(tavern_x, tavern_y + 100, tavern_w, 6, Color{ .r = 30, .g = 20, .b = 15 });

        // Title Header
        w.draw_text("TAVERN - COMMON ROOM", tavern_x + 16, tavern_y + 16, 2, Color{ .r = 251, .g = 191, .b = 36 });
        w.draw_text("(WARM FIREPLACE, CLINKING TANKARDS)", tavern_x + 16, tavern_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_inn_scene) {
        // The Gull and Anchor inn, upper landing (P14-02, D-016, P35-04)
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 20, .g = 12, .b = 15 });

        const hotel_x: i32 = 40;
        const hotel_y: i32 = 110;
        const hotel_w: i32 = w.width - 80;
        const hotel_h: i32 = w.height - 210;

        // Burgundy wallpaper
        w.fill_rect(hotel_x, hotel_y, hotel_w, hotel_h, Palette.hotel_wallpaper);
        w.draw_rect_outline(hotel_x, hotel_y, hotel_w, hotel_h, Color{ .r = 140, .g = 40, .b = 45 });

        // Dark mahogany wainscoting
        w.fill_rect(hotel_x, hotel_y + hotel_h - 120, hotel_w, 120, Palette.hotel_wainscot);
        w.draw_line(hotel_x, hotel_y + hotel_h - 120, hotel_x + hotel_w, hotel_y + hotel_h - 120, Color{ .r = 180, .g = 120, .b = 50 });

        // Calculate door positions aligned with world coordinates (Room 4: x=0, Room 7: x=16)
        const pt_r25 = world_to_screen(0, 0, w.width, w.height);
        const pt_r33 = world_to_screen(16, 0, w.width, w.height);

        // Door 4 (Tamsin's room)
        const d25_x = pt_r25.x - 35;
        w.fill_rect(d25_x, hotel_y + hotel_h - 260, 70, 140, Palette.hotel_door);
        w.draw_rect_outline(d25_x, hotel_y + hotel_h - 260, 70, 140, Color{ .r = 180, .g = 120, .b = 50 });
        w.draw_text(" 4", d25_x + 24, hotel_y + hotel_h - 250, 2, Color.wp_hover);

        // Door 7 (Captain Rook's room)
        const d33_x = pt_r33.x - 35;
        w.fill_rect(d33_x, hotel_y + hotel_h - 260, 70, 140, Palette.hotel_door);
        w.draw_rect_outline(d33_x, hotel_y + hotel_h - 260, 70, 140, Color{ .r = 180, .g = 120, .b = 50 });
        w.draw_text(" 7", d33_x + 24, hotel_y + hotel_h - 250, 2, Color.wp_hover);

        // Stairs down to the yard (aligned with the Stairs mark world_x = 32)
        const pt_exit = world_to_screen(32, 0, w.width, w.height);
        const ex_x = pt_exit.x - 35;
        w.fill_rect(ex_x, hotel_y + hotel_h - 260, 70, 140, Color{ .r = 45, .g = 25, .b = 15 });
        w.draw_rect_outline(ex_x, hotel_y + hotel_h - 260, 70, 140, Color{ .r = 180, .g = 120, .b = 50 });
        w.fill_circle(ex_x + 35, hotel_y + hotel_h - 260, 35, Color{ .r = 45, .g = 25, .b = 15 });
        w.draw_circle_outline(ex_x + 35, hotel_y + hotel_h - 260, 35, Color{ .r = 180, .g = 120, .b = 50 });
        // Daylight from the yard below
        w.fill_rect(ex_x + 8, hotel_y + hotel_h - 250, 54, 120, Color{ .r = 160, .g = 210, .b = 245, .a = 180 });
        w.draw_text("YARD", ex_x + 16, hotel_y + hotel_h - 280, 1, Color{ .r = 254, .g = 240, .b = 138 });
        w.draw_text("STAIRS", ex_x + 10, hotel_y + hotel_h - 268, 1, Color{ .r = 254, .g = 240, .b = 138 });

        // Brass sconces
        w.fill_circle(hotel_x + 40, hotel_y + 90, 6, Color.wp_hover);
        w.fill_circle(hotel_x + hotel_w - 40, hotel_y + 90, 6, Color.wp_hover);

        // Title
        w.draw_text("THE GULL AND ANCHOR - LANDING", hotel_x + 16, hotel_y + 16, 2, Color{ .r = 254, .g = 240, .b = 138 });
        w.draw_text("(TIMBER WALLS * ROOM 4 & ROOM 7)", hotel_x + 16, hotel_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_yard_scene) {
        // The Net Loft Yard behind the inn (P14-02, D-016, P35-04)
        // 1. Sky & Sun
        w.fill_rect(0, 0, w.width, w.height, Palette.garden_sky);

        const garden_x: i32 = 40;
        const garden_y: i32 = 110;
        const garden_w: i32 = w.width - 80;
        const garden_h: i32 = w.height - 210;

        // Sky gradient bands & clouds
        w.fill_rect(garden_x, garden_y, garden_w, 40, Color{ .r = 110, .g = 175, .b = 230 });
        w.fill_rect(garden_x, garden_y + 40, garden_w, 40, Color{ .r = 135, .g = 195, .b = 240 });
        w.fill_rect(garden_x, garden_y + 80, garden_w, 40, Color{ .r = 165, .g = 210, .b = 245 });

        // Warm afternoon sun (top right)
        const sun_cx = garden_x + garden_w - 180;
        const sun_cy = garden_y + 45;
        w.fill_circle(sun_cx, sun_cy, 24, Color{ .r = 254, .g = 240, .b = 138 });
        w.draw_circle_outline(sun_cx, sun_cy, 28, Color{ .r = 253, .g = 224, .b = 71 });
        w.draw_circle_outline(sun_cx, sun_cy, 34, Color{ .r = 250, .g = 204, .b = 21, .a = 140 });

        // White fluffy clouds
        w.fill_circle(garden_x + 460, garden_y + 35, 18, Color{ .r = 255, .g = 255, .b = 255, .a = 210 });
        w.fill_circle(garden_x + 485, garden_y + 30, 24, Color{ .r = 255, .g = 255, .b = 255, .a = 230 });
        w.fill_circle(garden_x + 510, garden_y + 35, 18, Color{ .r = 255, .g = 255, .b = 255, .a = 210 });

        w.fill_circle(garden_x + 780, garden_y + 50, 14, Color{ .r = 255, .g = 255, .b = 255, .a = 180 });
        w.fill_circle(garden_x + 800, garden_y + 45, 20, Color{ .r = 255, .g = 255, .b = 255, .a = 200 });
        w.fill_circle(garden_x + 820, garden_y + 50, 14, Color{ .r = 255, .g = 255, .b = 255, .a = 180 });

        // Distant headland hills
        w.fill_circle(garden_x + 600, garden_y + 140, 180, Color{ .r = 115, .g = 150, .b = 130 });
        w.fill_circle(garden_x + 850, garden_y + 150, 200, Color{ .r = 100, .g = 140, .b = 120 });
        w.fill_circle(garden_x + 1100, garden_y + 160, 220, Color{ .r = 90, .g = 130, .b = 110 });

        // Courtyard grass lawn (Right of terrace, from x=320 to garden_w)
        w.fill_rect(garden_x + 320, garden_y + 130, garden_w - 320, garden_h - 130, Palette.garden_grass);
        w.draw_rect_outline(garden_x, garden_y, garden_w, garden_h, Color{ .r = 40, .g = 90, .b = 40 });

        // Trimmed boxwood hedge along rear fence
        w.fill_rect(garden_x + 320, garden_y + 118, garden_w - 320, 26, Color{ .r = 30, .g = 85, .b = 35 });
        var hi: i32 = garden_x + 320;
        while (hi < garden_x + garden_w - 20) : (hi += 32) {
            w.fill_circle(hi + 16, garden_y + 122, 14, Color{ .r = 38, .g = 100, .b = 42 });
        }

        // 2. The inn's back wall (Left side: garden_x to garden_x + 320)
        const wing_w: i32 = 320;
        w.fill_rect(garden_x, garden_y, wing_w, garden_h, Color{ .r = 215, .g = 195, .b = 160 }); // Whitewashed stone
        w.draw_rect_outline(garden_x, garden_y, wing_w, garden_h, Color{ .r = 150, .g = 130, .b = 100 });

        // Limestone masonry block seams
        var my: i32 = garden_y + 30;
        var row_even = true;
        while (my < garden_y + garden_h) : (my += 28) {
            w.draw_line(garden_x, my, garden_x + wing_w, my, Color{ .r = 185, .g = 165, .b = 130 });
            const offset: i32 = if (row_even) 0 else 30;
            var mx: i32 = garden_x + offset;
            while (mx < garden_x + wing_w) : (mx += 60) {
                w.draw_line(mx, my, mx, my + 28, Color{ .r = 185, .g = 165, .b = 130 });
            }
            row_even = !row_even;
        }

        // Ivy vines creeping up hotel wall
        w.fill_circle(garden_x + 30, garden_y + 90, 20, Color{ .r = 35, .g = 100, .b = 40 });
        w.fill_circle(garden_x + 45, garden_y + 130, 24, Color{ .r = 45, .g = 120, .b = 50 });
        w.fill_circle(garden_x + 25, garden_y + 180, 22, Color{ .r = 35, .g = 95, .b = 38 });
        w.fill_circle(garden_x + 40, garden_y + 230, 26, Color{ .r = 50, .g = 130, .b = 55 });
        w.fill_circle(garden_x + 300, garden_y + 110, 18, Color{ .r = 35, .g = 100, .b = 40 });
        w.fill_circle(garden_x + 310, garden_y + 160, 22, Color{ .r = 45, .g = 120, .b = 50 });

        // Upper-floor window with dark green shutters
        const win_x = garden_x + 110;
        const win_y = garden_y + 40;
        w.fill_rect(win_x, win_y, 80, 100, Color{ .r = 25, .g = 35, .b = 50 }); // Window glass
        w.draw_rect_outline(win_x, win_y, 80, 100, Color{ .r = 140, .g = 120, .b = 90 });
        // Window panes
        w.draw_line(win_x + 40, win_y, win_x + 40, win_y + 100, Color.white);
        w.draw_line(win_x, win_y + 50, win_x + 80, win_y + 50, Color.white);
        // Left & right wooden shutters (olive green)
        w.fill_rect(win_x - 30, win_y, 28, 100, Color{ .r = 45, .g = 80, .b = 55 });
        w.draw_rect_outline(win_x - 30, win_y, 28, 100, Color{ .r = 30, .g = 55, .b = 38 });
        w.fill_rect(win_x + 82, win_y, 28, 100, Color{ .r = 45, .g = 80, .b = 55 });
        w.draw_rect_outline(win_x + 82, win_y, 28, 100, Color{ .r = 30, .g = 55, .b = 38 });
        // Window sill with red geranium flower box
        w.fill_rect(win_x - 10, win_y + 98, 100, 14, Color{ .r = 160, .g = 75, .b = 45 });
        w.fill_circle(win_x + 10, win_y + 94, 6, Color{ .r = 239, .g = 68, .b = 68 });
        w.fill_circle(win_x + 35, win_y + 94, 6, Color{ .r = 244, .g = 63, .b = 94 });
        w.fill_circle(win_x + 60, win_y + 94, 6, Color{ .r = 239, .g = 68, .b = 68 });

        // Ground floor arched entrance door (aligned with GardenPath world_x = 0)
        const pt_path = world_to_screen(0, 0, w.width, w.height);
        const door_x = pt_path.x - 45;
        const door_y = garden_y + garden_h - 220;
        w.fill_rect(door_x, door_y, 90, 140, Color{ .r = 45, .g = 25, .b = 15 }); // Dark carved oak
        w.draw_rect_outline(door_x, door_y, 90, 140, Color{ .r = 180, .g = 130, .b = 70 });
        // Arch top
        w.fill_circle(door_x + 45, door_y, 45, Color{ .r = 45, .g = 25, .b = 15 });
        w.draw_circle_outline(door_x + 45, door_y, 45, Color{ .r = 180, .g = 130, .b = 70 });
        // Glass window panels with warm hallway interior light
        w.fill_rect(door_x + 10, door_y + 10, 30, 50, Color{ .r = 254, .g = 240, .b = 138, .a = 200 });
        w.fill_rect(door_x + 50, door_y + 10, 30, 50, Color{ .r = 254, .g = 240, .b = 138, .a = 200 });
        w.draw_rect_outline(door_x + 10, door_y + 10, 30, 50, Color{ .r = 180, .g = 130, .b = 70 });
        w.draw_rect_outline(door_x + 50, door_y + 10, 30, 50, Color{ .r = 180, .g = 130, .b = 70 });
        // Brass handle
        w.fill_circle(door_x + 78, door_y + 75, 4, Color{ .r = 250, .g = 204, .b = 21 });
        // Inn back door header
        w.fill_rect(door_x - 10, door_y - 24, 110, 18, Color{ .r = 30, .g = 20, .b = 15 });
        w.draw_rect_outline(door_x - 10, door_y - 24, 110, 18, Color{ .r = 250, .g = 204, .b = 21 });
        w.draw_text("INN DOOR", door_x + 4, door_y - 20, 1, Color{ .r = 254, .g = 240, .b = 138 });

        // 3. Terracotta Patio Terrace (near hotel, left foreground)
        const terrace_w: i32 = 320;
        w.fill_rect(garden_x, garden_y + garden_h - 100, terrace_w, 100, Color{ .r = 185, .g = 95, .b = 65 }); // Terracotta
        // Grout tiles
        var ty: i32 = garden_y + garden_h - 100;
        while (ty < garden_y + garden_h) : (ty += 25) {
            w.draw_line(garden_x, ty, garden_x + terrace_w, ty, Color{ .r = 145, .g = 70, .b = 45 });
        }
        var tx: i32 = garden_x;
        while (tx < garden_x + terrace_w) : (tx += 30) {
            w.draw_line(tx, garden_y + garden_h - 100, tx, garden_y + garden_h, Color{ .r = 145, .g = 70, .b = 45 });
        }

        // 4. Centerpiece: stone trough (between the yard and the gate)
        const fountain_x = garden_x + 400;
        const fountain_y = garden_y + garden_h - 80;
        // Stone base & pillar
        w.fill_rect(fountain_x - 14, fountain_y + 10, 28, 36, Color{ .r = 160, .g = 150, .b = 140 });
        w.draw_rect_outline(fountain_x - 14, fountain_y + 10, 28, 36, Color{ .r = 110, .g = 100, .b = 95 });
        // Lower bowl
        w.fill_circle(fountain_x, fountain_y + 10, 32, Color{ .r = 175, .g = 165, .b = 155 });
        w.draw_circle_outline(fountain_x, fountain_y + 10, 32, Color{ .r = 120, .g = 110, .b = 105 });
        w.fill_circle(fountain_x, fountain_y + 10, 26, Color{ .r = 56, .g = 189, .b = 248, .a = 210 }); // Water
        // Upper pillar & small bowl
        w.fill_rect(fountain_x - 7, fountain_y - 18, 14, 26, Color{ .r = 160, .g = 150, .b = 140 });
        w.fill_circle(fountain_x, fountain_y - 18, 16, Color{ .r = 175, .g = 165, .b = 155 });
        w.fill_circle(fountain_x, fountain_y - 18, 12, Color{ .r = 56, .g = 189, .b = 248, .a = 210 });

        // 5. Net-loft fence (x = 360 to garden_w)
        const fence_start_x = garden_x + 340;
        const fence_w = garden_w - 340;
        const fence_y = garden_y + garden_h - 180;
        // Fence horizontal support rails
        w.fill_rect(fence_start_x, fence_y - 8, fence_w, 10, Color{ .r = 135, .g = 85, .b = 40 });
        w.fill_rect(fence_start_x, fence_y + 34, fence_w, 10, Color{ .r = 135, .g = 85, .b = 40 });

        // Vertical pickets
        var p_i: i32 = fence_start_x;
        while (p_i < garden_x + garden_w - 60) : (p_i += 22) {
            // Skip pickets where the hole is located (around pt_fence.x = 604)
            if (p_i >= 580 and p_i <= 630) {
                p_i += 22;
                continue;
            }

            // Pointed tip
            w.draw_line(p_i + 5, fence_y - 32, p_i, fence_y - 22, Color{ .r = 100, .g = 60, .b = 28 });
            w.draw_line(p_i + 5, fence_y - 32, p_i + 10, fence_y - 22, Color{ .r = 100, .g = 60, .b = 28 });
            w.fill_rect(p_i, fence_y - 22, 11, 74, Palette.garden_fence);
            w.draw_rect_outline(p_i, fence_y - 22, 11, 74, Color{ .r = 100, .g = 60, .b = 28 });
        }

        // 6. Gap under the gate (hotspot at world_x = 18, screen x ≈ 604)
        const pt_fence = world_to_screen(18, 0, w.width, w.height);
        const hole_x = pt_fence.x - 30;
        const hole_y = fence_y + 8;
        const hole_w: i32 = 60;
        const hole_h: i32 = 46;

        // Broken jagged pickets above hole
        w.fill_rect(hole_x + 4, fence_y - 22, 11, 28, Palette.garden_fence);
        w.fill_rect(hole_x + 24, fence_y - 22, 11, 22, Palette.garden_fence);
        w.fill_rect(hole_x + 44, fence_y - 22, 11, 26, Palette.garden_fence);

        // The escape opening through to priest's property
        w.fill_rect(hole_x, hole_y, hole_w, hole_h, Color{ .r = 20, .g = 30, .b = 18 });
        w.draw_rect_outline(hole_x, hole_y, hole_w, hole_h, Color{ .r = 120, .g = 70, .b = 30 });
        w.draw_text("GATE GAP", hole_x + 6, hole_y - 12, 1, Color{ .r = 250, .g = 204, .b = 21 });

        // Masking tape indicator if taped
        if (status_of(frame).gap_taped) {
            // Wide tape band stretched taut across hole
            w.fill_rect(hole_x - 8, hole_y + 16, hole_w + 16, 12, Color{ .r = 254, .g = 243, .b = 199 });
            w.draw_rect_outline(hole_x - 8, hole_y + 16, hole_w + 16, 12, Color{ .r = 217, .g = 119, .b = 6 });

            if (status_of(frame).gap_has_fur) {
                // Thick tuft of grey dog fur stuck to the tape!
                w.fill_rect(hole_x + 14, hole_y + 13, 32, 18, Palette.beard_grey);
                w.draw_rect_outline(hole_x + 14, hole_y + 13, 32, 18, Color{ .r = 250, .g = 204, .b = 21 });
                w.draw_text("★ GREY DOG FUR STUCK TO TAPE ★", hole_x - 45, hole_y - 28, 1, Color{ .r = 250, .g = 204, .b = 21 });
            } else {
                w.draw_text("[SAIL TAPE STRETCHED]", hole_x - 30, hole_y - 28, 1, Color.wp_hover);
            }
        }

        // 7. Rain barrel and Bramble's bed (world_x = 34, screen x ≈ 892)
        const pt_cat = world_to_screen(34, 0, w.width, w.height);
        const shrub_x = pt_cat.x;
        const shrub_y = pt_cat.y - 48;

        // Wooden bench beside the barrel
        w.fill_rect(shrub_x - 70, shrub_y + 20, 60, 24, Color{ .r = 115, .g = 75, .b = 40 });
        w.draw_rect_outline(shrub_x - 70, shrub_y + 20, 60, 24, Color{ .r = 75, .g = 45, .b = 22 });
        w.fill_rect(shrub_x - 68, shrub_y + 44, 8, 30, Color{ .r = 85, .g = 50, .b = 25 });
        w.fill_rect(shrub_x - 22, shrub_y + 44, 8, 30, Color{ .r = 85, .g = 50, .b = 25 });
        // Terracotta pot on bench
        w.fill_rect(shrub_x - 62, shrub_y + 8, 16, 12, Color{ .r = 190, .g = 90, .b = 55 });
        // Watering can on the bench
        w.fill_rect(shrub_x - 40, shrub_y + 4, 12, 16, Color{ .r = 56, .g = 189, .b = 248 });
        w.fill_rect(shrub_x - 38, shrub_y - 2, 8, 6, Color.white);

        // Net pile and rope coils
        w.fill_circle(shrub_x + 10, shrub_y - 5, 26, Color{ .r = 105, .g = 100, .b = 90 });
        w.fill_circle(shrub_x + 35, shrub_y + 5, 24, Color{ .r = 90, .g = 85, .b = 78 });
        w.fill_circle(shrub_x - 5, shrub_y + 10, 22, Color{ .r = 120, .g = 112, .b = 100 });
        // Cork floats on the nets
        w.fill_circle(shrub_x + 10, shrub_y - 18, 6, Color{ .r = 234, .g = 140, .b = 50 });
        w.fill_circle(shrub_x + 28, shrub_y - 8, 6, Color{ .r = 234, .g = 140, .b = 50 });
        w.fill_circle(shrub_x - 2, shrub_y - 4, 6, Color{ .r = 234, .g = 140, .b = 50 });
        w.fill_circle(shrub_x + 20, shrub_y + 12, 6, Color{ .r = 234, .g = 140, .b = 50 });

        // 8. Far right: archway toward the harbour office
        const gate_x = garden_x + garden_w - 75;
        const gate_y = garden_y + garden_h - 220;
        w.fill_rect(gate_x, gate_y, 65, 140, Color{ .r = 140, .g = 130, .b = 115 });
        w.draw_rect_outline(gate_x, gate_y, 65, 140, Color{ .r = 95, .g = 85, .b = 75 });
        w.fill_circle(gate_x + 32, gate_y, 32, Color{ .r = 140, .g = 130, .b = 115 });
        // Iron gate bars
        w.fill_rect(gate_x + 10, gate_y, 45, 130, Color{ .r = 18, .g = 22, .b = 30 });
        w.draw_line(gate_x + 20, gate_y, gate_x + 20, gate_y + 130, Color{ .r = 80, .g = 90, .b = 100 });
        w.draw_line(gate_x + 32, gate_y, gate_x + 32, gate_y + 130, Color{ .r = 80, .g = 90, .b = 100 });
        w.draw_line(gate_x + 44, gate_y, gate_x + 44, gate_y + 130, Color{ .r = 80, .g = 90, .b = 100 });
        w.draw_text("HARBOUR", gate_x + 2, gate_y - 18, 1, Color{ .r = 250, .g = 204, .b = 21 });
        w.draw_text("-> OFFICE", gate_x + 2, gate_y - 6, 1, Color{ .r = 250, .g = 204, .b = 21 });

        // 9. Scene Title & Header
        w.draw_text("THE GULL AND ANCHOR - NET LOFT YARD", garden_x + 16, garden_y + 16, 2, Color{ .r = 251, .g = 191, .b = 36 });
        w.draw_text("(NET PILES * RAIN BARREL * A GAP UNDER THE GATE)", garden_x + 16, garden_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_office_scene) {
        // The Harbour Office, where Purser Wick keeps the berths (P14-02, D-016, P35-04)
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 25, .g = 20, .b = 20 });

        const shop_x: i32 = 40;
        const shop_y: i32 = 110;
        const shop_w: i32 = w.width - 80;
        const shop_h: i32 = w.height - 210;

        w.fill_rect(shop_x, shop_y, shop_w, shop_h, Palette.rental_wall);
        w.draw_rect_outline(shop_x, shop_y, shop_w, shop_h, Color{ .r = 110, .g = 95, .b = 85 });

        // Stone floor
        w.fill_rect(shop_x, shop_y + shop_h - 100, shop_w, 100, Color{ .r = 45, .g = 40, .b = 38 });

        // Tide table on the wall
        const map_x = shop_x + 60;
        w.fill_rect(map_x, shop_y + 55, 140, 90, Color{ .r = 254, .g = 243, .b = 199 });
        w.draw_rect_outline(map_x, shop_y + 55, 140, 90, Color{ .r = 180, .g = 83, .b = 9 });
        w.draw_text("TIDE TABLE", map_x + 8, shop_y + 65, 1, Color{ .r = 120, .g = 53, .b = 15 });
        w.draw_text("TO GREYHAVEN", map_x + 8, shop_y + 80, 1, Color{ .r = 180, .g = 83, .b = 9 });

        // Berth counter (aligned with CounterMark world_x = 16)
        const pt_counter = world_to_screen(16, 0, w.width, w.height);
        const cnt_x = pt_counter.x - 110;
        w.fill_rect(cnt_x, shop_y + shop_h - 180, 220, 80, Palette.rental_counter);
        w.draw_rect_outline(cnt_x, shop_y + shop_h - 180, 220, 80, Color{ .r = 217, .g = 119, .b = 6 });
        w.draw_text("BERTH COUNTER", cnt_x + 20, shop_y + shop_h - 165, 2, Color{ .r = 60, .g = 35, .b = 15 });

        // The packet boat seen through the window (aligned with the Quay mark world_x = 32)
        const pt_quay = world_to_screen(32, 0, w.width, w.height);
        const mc_x = pt_quay.x - 65;
        // Hull, mast, and sail
        w.fill_rect(mc_x + 10, shop_y + shop_h - 120, 110, 22, Palette.boat_red);
        w.fill_rect(mc_x + 22, shop_y + shop_h - 98, 86, 8, Color{ .r = 120, .g = 30, .b = 30 });
        w.fill_rect(mc_x + 62, shop_y + shop_h - 190, 4, 70, Color{ .r = 120, .g = 80, .b = 50 });
        w.fill_rect(mc_x + 68, shop_y + shop_h - 182, 40, 52, Color{ .r = 240, .g = 235, .b = 220 });
        w.draw_line(mc_x + 10, shop_y + shop_h - 90, mc_x + 120, shop_y + shop_h - 90, Color{ .r = 56, .g = 189, .b = 248 });

        if (status_of(frame).berth_taken) {
            w.draw_text("[BERTH: TAMSIN!]", mc_x - 10, shop_y + shop_h - 210, 2, Color.status_running);
        } else {
            w.draw_text("[BERTH: ROOK]", mc_x - 10, shop_y + shop_h - 210, 2, Color.cue_alert);
        }

        // Title
        w.draw_text("BRACKWATER - HARBOUR OFFICE", shop_x + 16, shop_y + 16, 2, Color{ .r = 251, .g = 191, .b = 36 });
        w.draw_text("(THE PACKET BOAT TO GREYHAVEN * PURSER WICK AT THE COUNTER)", shop_x + 16, shop_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_tidewalk_scene) {
        // Brackwater Tidewalk (P15-02, P35-02)
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 10, .g = 15, .b = 30 }); // Deep night sky

        const road_x: i32 = 40;
        const road_y: i32 = 110;
        const road_w: i32 = w.width - 80;
        const road_h: i32 = w.height - 210;

        // Pine tree silhouettes and mountain ridges
        w.fill_rect(road_x, road_y + 40, road_w, road_h - 40, Color{ .r = 15, .g = 22, .b = 38 });
        // Yellow crescent moon
        w.fill_circle(road_x + road_w - 120, road_y + 60, 24, Color{ .r = 254, .g = 240, .b = 138 });
        w.fill_circle(road_x + road_w - 112, road_y + 54, 20, Color{ .r = 10, .g = 15, .b = 30 });

        // Dark cobblestone harbour walk
        w.fill_rect(road_x, road_y + road_h - 130, road_w, 130, Color{ .r = 30, .g = 35, .b = 45 });
        w.draw_rect_outline(road_x, road_y + road_h - 130, road_w, 130, Color{ .r = 60, .g = 70, .b = 85 });

        // Roadside iron lantern
        w.fill_rect(road_x + 80, road_y + road_h - 190, 6, 60, Color.black);
        w.fill_circle(road_x + 83, road_y + road_h - 195, 10, Color{ .r = 245, .g = 158, .b = 11, .a = 220 });

        // Header
        w.draw_text("BRACKWATER - THE TIDEWALK", road_x + 16, road_y + 16, 2, Color{ .r = 251, .g = 191, .b = 36 });
        w.draw_text("(PATROLLING FENCERS * BARBED DUELS * LEARNED COMEBACKS)", road_x + 16, road_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_fencing_yard_scene) {
        // Mistress Vell's fencing yard
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 12, .g = 25, .b = 18 });

        const s_x: i32 = 40;
        const s_y: i32 = 110;
        const s_w: i32 = w.width - 80;
        const s_h: i32 = w.height - 210;

        w.fill_rect(s_x, s_y, s_w, s_h, Color{ .r = 20, .g = 45, .b = 30 });
        w.draw_rect_outline(s_x, s_y, s_w, s_h, Color{ .r = 34, .g = 80, .b = 50 });

        // Training circle
        const center_x = s_x + @divTrunc(s_w, 2);
        w.draw_circle_outline(center_x, s_y + s_h - 80, 70, Color{ .r = 250, .g = 204, .b = 21 });

        // Timber fence & gate
        w.fill_rect(s_x + 60, s_y + s_h - 160, 140, 15, Color{ .r = 160, .g = 120, .b = 60 });

        // Target dummy
        w.fill_circle(s_x + s_w - 140, s_y + s_h - 120, 16, Color{ .r = 217, .g = 119, .b = 6 });
        w.fill_rect(s_x + s_w - 144, s_y + s_h - 104, 8, 30, Color{ .r = 120, .g = 70, .b = 30 });

        // Header
        w.draw_text("VELL'S FENCING YARD", s_x + 16, s_y + 16, 2, Color{ .r = 251, .g = 191, .b = 36 });
        w.draw_text("(MASTER VARIANTS * SAME COMEBACKS * TIER CHECKS)", s_x + 16, s_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_lantern_scene) {
        // The Drowned Lantern
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 30, .g = 18, .b = 12 });

        const b_x: i32 = 40;
        const b_y: i32 = 110;
        const b_w: i32 = w.width - 80;
        const b_h: i32 = w.height - 210;

        w.fill_rect(b_x, b_y, b_w, b_h, Color{ .r = 55, .g = 32, .b = 20 });
        w.draw_rect_outline(b_x, b_y, b_w, b_h, Color{ .r = 120, .g = 75, .b = 40 });

        // Oak bar counter. The counter and its sign sit above the message band's tallest top,
        // which would otherwise cover them (D-124).
        w.fill_rect(b_x + 80, b_y + b_h - 190, 260, 60, Color{ .r = 90, .g = 50, .b = 28 });
        w.draw_rect_outline(b_x + 80, b_y + b_h - 190, 260, 60, Color{ .r = 160, .g = 95, .b = 45 });
        w.draw_text("CIDER BAR", b_x + 100, b_y + b_h - 175, 2, Color{ .r = 254, .g = 240, .b = 138 });

        // Cider barrel
        w.fill_circle(b_x + b_w - 160, b_y + b_h - 150, 30, Color{ .r = 40, .g = 25, .b = 18 });
        w.draw_circle_outline(b_x + b_w - 160, b_y + b_h - 150, 30, Color{ .r = 180, .g = 120, .b = 50 });
        w.draw_text("CIDER", b_x + b_w - 180, b_y + b_h - 156, 2, Color{ .r = 239, .g = 68, .b = 68 });

        // Header
        w.draw_text("THE DROWNED LANTERN - BRACKWATER", b_x + 16, b_y + 16, 2, Color{ .r = 251, .g = 191, .b = 36 });
        w.draw_text("(BARKEEP AT THE TAPS * CONVERSATIONAL REPETITION FATIGUE)", b_x + 16, b_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_village_scene) {
        // The Living Village: Multi-Building Settlement & Social Graph HUD (P18-03, D-021)
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 16, .g = 28, .b = 20 });

        const v_x: i32 = 228;
        const v_y: i32 = 82;
        const v_w: i32 = w.width - 490;
        const v_h: i32 = w.height - 178;

        // Verdant village green commons
        w.fill_rect(v_x, v_y, v_w, v_h, Color{ .r = 26, .g = 52, .b = 32 });
        w.draw_rect_outline(v_x, v_y, v_w, v_h, Color{ .r = 65, .g = 110, .b = 70 });

        // Header Banner inside village commons
        w.draw_text("THE LIVING VILLAGE - EMERGENT SIMULATION SANDBOX", v_x + 14, v_y + 10, 2, Color{ .r = 251, .g = 191, .b = 36 });
        w.draw_text("(AUTONOMOUS DRIVES * PROPERTY THEFT * WITNESS RUMORS * JUSTICE CASCADE)", v_x + 14, v_y + 30, 1, Color.hud_subtext);

        // 1. Bakery (Upper-left landmark at world (2, -10))
        const pt_bakery = world_to_screen(2, -10, w.width, w.height);
        w.fill_rect(pt_bakery.x - 62, pt_bakery.y - 44, 124, 72, Color{ .r = 120, .g = 55, .b = 35 });
        w.draw_rect_outline(pt_bakery.x - 62, pt_bakery.y - 44, 124, 72, Color{ .r = 245, .g = 158, .b = 11 });
        w.draw_text("VILLAGE BAKERY", pt_bakery.x - 46, pt_bakery.y - 38, 1, Color{ .r = 254, .g = 240, .b = 138 });

        // 2. Farm & Granary (Lower-left landmark at world (2, 6))
        const pt_farm = world_to_screen(2, 6, w.width, w.height);
        w.fill_rect(pt_farm.x - 62, pt_farm.y - 36, 124, 72, Color{ .r = 95, .g = 75, .b = 30 });
        w.draw_rect_outline(pt_farm.x - 62, pt_farm.y - 36, 124, 72, Color{ .r = 234, .g = 179, .b = 8 });
        // Golden wheat rows
        w.draw_line(pt_farm.x - 50, pt_farm.y - 12, pt_farm.x + 50, pt_farm.y - 12, Color{ .r = 250, .g = 204, .b = 21 });
        w.draw_line(pt_farm.x - 50, pt_farm.y - 4, pt_farm.x + 50, pt_farm.y - 4, Color{ .r = 250, .g = 204, .b = 21 });
        w.draw_text("WHEAT FARM", pt_farm.x - 34, pt_farm.y - 30, 1, Color{ .r = 254, .g = 240, .b = 138 });

        // 3. Town Square & Fountain (Center landmark at world (15, -2))
        const pt_sq = world_to_screen(15, -2, w.width, w.height);
        w.fill_circle(pt_sq.x, pt_sq.y, 56, Color{ .r = 75, .g = 85, .b = 99 });
        w.draw_circle_outline(pt_sq.x, pt_sq.y, 56, Color{ .r = 156, .g = 163, .b = 175 });
        w.fill_circle(pt_sq.x, pt_sq.y - 18, 18, Color{ .r = 56, .g = 189, .b = 248, .a = 210 });
        w.draw_circle_outline(pt_sq.x, pt_sq.y - 18, 18, Color.white);
        w.draw_text("TOWN SQUARE", pt_sq.x - 36, pt_sq.y - 50, 1, Color.white);

        // 4. Cottages (Bottom-center landmark at world (15, 9))
        const pt_cot = world_to_screen(15, 9, w.width, w.height);
        w.fill_rect(pt_cot.x - 64, pt_cot.y - 32, 128, 64, Color{ .r = 85, .g = 60, .b = 42 });
        w.draw_rect_outline(pt_cot.x - 64, pt_cot.y - 32, 128, 64, Color{ .r = 180, .g = 130, .b = 80 });
        w.draw_text("COTTAGES (SLEEP)", pt_cot.x - 50, pt_cot.y - 26, 1, Color{ .r = 253, .g = 230, .b = 138 });

        // 5. Village Tavern (Upper-right landmark at world (28, -10))
        const pt_tav = world_to_screen(28, -10, w.width, w.height);
        w.fill_rect(pt_tav.x - 62, pt_tav.y - 44, 124, 72, Color{ .r = 78, .g = 38, .b = 26 });
        w.draw_rect_outline(pt_tav.x - 62, pt_tav.y - 44, 124, 72, Color{ .r = 217, .g = 119, .b = 6 });
        w.draw_text("VILLAGE TAVERN", pt_tav.x - 46, pt_tav.y - 38, 1, Color{ .r = 254, .g = 240, .b = 138 });

        // 6. Sheriff's Post & Jail (Lower-right landmark at world (28, 6))
        const pt_sh = world_to_screen(28, 6, w.width, w.height);
        w.fill_rect(pt_sh.x - 62, pt_sh.y - 36, 124, 72, Color{ .r = 30, .g = 45, .b = 75 });
        w.draw_rect_outline(pt_sh.x - 62, pt_sh.y - 36, 124, 72, Color{ .r = 96, .g = 165, .b = 250 });
        // Iron jail cell bars on right side of Sheriff's Post
        var bar_x: i32 = pt_sh.x + 18;
        while (bar_x <= pt_sh.x + 52) : (bar_x += 8) {
            w.draw_line(bar_x, pt_sh.y - 20, bar_x, pt_sh.y + 28, Color{ .r = 148, .g = 163, .b = 184 });
        }
        w.draw_text("SHERIFF & JAIL", pt_sh.x - 54, pt_sh.y - 30, 1, Color{ .r = 147, .g = 197, .b = 253 });

        // Left HUD Panel: Autonomous Villager Physiological Drives (P18-01)
        const lp_x: i32 = 12;
        const lp_y: i32 = 82;
        const lp_w: i32 = 208;
        const lp_h: i32 = w.height - 178;
        w.fill_rect(lp_x, lp_y, lp_w, lp_h, Color{ .r = 12, .g = 19, .b = 34, .a = 240 });
        w.draw_rect_outline(lp_x, lp_y, lp_w, lp_h, Color{ .r = 71, .g = 85, .b = 105 });
        w.draw_text("VILLAGER DRIVES (P18-01)", lp_x + 10, lp_y + 10, 1, Color.wp_hover);

        var dy_cursor: i32 = lp_y + 28;
        for (status_of(frame).villager_drives[0..status_of(frame).villager_drive_count]) |vd| {
            const vname = vd.get_name();
            const act_label = switch (vd.activity) {
                0 => "Work",
                1 => "Patrol",
                2 => "Eat",
                3 => "Sleep",
                4 => "Social",
                5 => "STEAL!",
                6 => "Flee!",
                7 => "Hunt!",
                8 => "JAILED",
                else => "Idle",
            };
            var line_buf: [64]u8 = undefined;
            const hdr = std.fmt.bufPrint(&line_buf, "{s} ({d}g) [{s}]", .{ vname, vd.gold, act_label }) catch vname;
            const hdr_col = if (vd.is_arrested)
                Color.cue_alert
            else if (vd.knows_rumor)
                Color.wp_hover
            else
                Color.white;
            w.draw_text(hdr, lp_x + 8, dy_cursor, 1, hdr_col);
            dy_cursor += 12;

            // Hunger Bar
            w.draw_text("Hng:", lp_x + 8, dy_cursor, 1, Color.hud_subtext);
            w.fill_rect(lp_x + 38, dy_cursor + 1, 100, 6, Color{ .r = 30, .g = 41, .b = 59 });
            const h_col = if (vd.hunger >= 80)
                Color.cue_alert
            else if (vd.hunger >= 55)
                Color.status_paused
            else
                Color.status_running;
            w.fill_rect(lp_x + 38, dy_cursor + 1, @as(i32, vd.hunger), 6, h_col);
            dy_cursor += 10;

            // Energy Bar
            w.draw_text("Eng:", lp_x + 8, dy_cursor, 1, Color.hud_subtext);
            w.fill_rect(lp_x + 38, dy_cursor + 1, 100, 6, Color{ .r = 30, .g = 41, .b = 59 });
            w.fill_rect(lp_x + 38, dy_cursor + 1, @as(i32, vd.energy), 6, Color.wp_target);
            dy_cursor += 16;
        }

        // Right HUD Panel: Live Social Graph & Emergence Status (P18-02, P18-03)
        const rp_w: i32 = 242;
        const rp_x: i32 = w.width - rp_w - 12;
        const rp_y: i32 = 82;
        const rp_h: i32 = w.height - 178;
        w.fill_rect(rp_x, rp_y, rp_w, rp_h, Color{ .r = 12, .g = 19, .b = 34, .a = 240 });
        w.draw_rect_outline(rp_x, rp_y, rp_w, rp_h, Color{ .r = 71, .g = 85, .b = 105 });
        w.draw_text("EMERGENCE & SOCIAL GRAPH", rp_x + 10, rp_y + 10, 1, Color.wp_hover);

        var ry_cursor: i32 = rp_y + 28;
        const crime_str = if (status_of(frame).village_crime_active) "1. Theft:   COMMITTED!" else "1. Theft:   None";
        w.draw_text(crime_str, rp_x + 10, ry_cursor, 1, if (status_of(frame).village_crime_active) Color.cue_alert else Color.hud_subtext);
        ry_cursor += 14;

        const war_str = if (status_of(frame).village_warrant_active) "2. Warrant: ACTIVE HUNT!" else "2. Warrant: None";
        w.draw_text(war_str, rp_x + 10, ry_cursor, 1, if (status_of(frame).village_warrant_active) Color.status_paused else Color.hud_subtext);
        ry_cursor += 14;

        const arr_str = if (status_of(frame).village_arrest_made) "3. Justice: ARRESTED & JAILED!" else "3. Justice: Peace / Pending";
        w.draw_text(arr_str, rp_x + 10, ry_cursor, 1, if (status_of(frame).village_arrest_made) Color.status_running else Color.hud_subtext);
        ry_cursor += 18;

        w.draw_line(rp_x + 8, ry_cursor, rp_x + rp_w - 8, ry_cursor, Color{ .r = 51, .g = 65, .b = 85 });
        ry_cursor += 8;
        w.draw_text("RELATIONAL EDGES (WORLD):", rp_x + 10, ry_cursor, 1, Color.hud_subtext);
        ry_cursor += 14;

        var edge_i: usize = 0;
        while (edge_i < status_of(frame).social_edge_count and ry_cursor < rp_y + rp_h - 16) : (edge_i += 1) {
            const se = &status_of(frame).social_edges[edge_i];
            const rel_tag = switch (se.kind) {
                0 => "Friend",
                1 => "Grudge",
                2 => "Rumor",
                3 => "Warrant",
                4 => "Arrested",
                else => "Edge",
            };
            const ecol = switch (se.kind) {
                0 => Color{ .r = 74, .g = 222, .b = 128 },
                1 => Color{ .r = 251, .g = 146, .b = 60 },
                2 => Color{ .r = 250, .g = 204, .b = 21 },
                3 => Color.cue_alert,
                4 => Color.wp_target,
                else => Color.white,
            };
            var ebuf: [64]u8 = undefined;
            const estr = std.fmt.bufPrint(&ebuf, "* {s}({s}, {s})", .{ rel_tag, se.get_from(), se.get_to() }) catch "";
            w.draw_text(estr, rp_x + 10, ry_cursor, 1, ecol);
            ry_cursor += 13;
        }
    } else if (sc.is_lamp_point_scene) {
        // Lamp Point, the headland under the ruined lighthouse (P20-02, D-023, P35-05)
        // 1. Sky, and the sea beyond the cliff edge
        w.fill_rect(0, 0, w.width, w.height, Palette.point_sky);

        const yard_x: i32 = 40;
        const yard_y: i32 = 110;
        const yard_w: i32 = w.width - 80;
        const yard_h: i32 = w.height - 210;

        w.fill_rect(yard_x, yard_y + 60, yard_w, 90, Palette.point_sea);
        var wave_x: i32 = yard_x + 220;
        while (wave_x + 90 < yard_x + yard_w) : (wave_x += 130) {
            w.draw_line(wave_x, yard_y + 90, wave_x + 40, yard_y + 90, Color{ .r = 200, .g = 215, .b = 225 });
            w.draw_line(wave_x + 60, yard_y + 120, wave_x + 90, yard_y + 120, Color{ .r = 170, .g = 195, .b = 210 });
        }

        // 2. Headland turf, with thrift tufts
        w.fill_rect(yard_x, yard_y + 150, yard_w, yard_h - 150, Palette.point_turf);
        var tuft_x: i32 = yard_x + 200;
        while (tuft_x < yard_x + yard_w - 30) : (tuft_x += 97) {
            w.fill_circle(tuft_x, yard_y + yard_h - 30, 5, Color{ .r = 214, .g = 120, .b = 170 });
            w.fill_circle(tuft_x + 40, yard_y + 175, 4, Color{ .r = 214, .g = 120, .b = 170 });
        }

        // 3. The ruined lighthouse on the left: whitewashed tower, a red band, the lamp room
        //    open to the sky
        const tower_x: i32 = yard_x + 40;
        const tower_w: i32 = 100;
        const tower_top: i32 = yard_y - 30;
        const tower_h: i32 = yard_h - 60;
        w.fill_rect(tower_x, tower_top, tower_w, tower_h, Palette.lighthouse_stone);
        w.draw_rect_outline(tower_x, tower_top, tower_w, tower_h, Color{ .r = 95, .g = 90, .b = 85 });
        w.fill_rect(tower_x, tower_top + 90, tower_w, 24, Color{ .r = 170, .g = 50, .b = 45 });
        w.fill_rect(tower_x + 38, tower_top + tower_h - 60, 24, 60, Color{ .r = 40, .g = 34, .b = 30 });
        w.fill_rect(tower_x - 10, tower_top - 10, tower_w + 20, 10, Color{ .r = 60, .g = 58, .b = 56 });
        w.draw_line(tower_x + 10, tower_top - 10, tower_x + 30, tower_top - 40, Color{ .r = 60, .g = 58, .b = 56 });
        w.draw_line(tower_x + 90, tower_top - 10, tower_x + 70, tower_top - 34, Color{ .r = 60, .g = 58, .b = 56 });
        w.draw_rect_outline(yard_x, yard_y, yard_w, yard_h, Color{ .r = 40, .g = 55, .b = 40 });

        // 4. The cellar hatch, propped open (at HatchMark)
        const pt_hatch = world_to_screen(28, 0, w.width, w.height);
        const hatch_x = pt_hatch.x - 45;
        const hatch_y = yard_y + yard_h - 150;
        w.fill_rect(hatch_x, hatch_y, 90, 60, Color{ .r = 20, .g = 18, .b = 16 });
        w.draw_rect_outline(hatch_x, hatch_y, 90, 60, Color{ .r = 100, .g = 65, .b = 30 });
        var step_y: i32 = hatch_y + 10;
        while (step_y < hatch_y + 56) : (step_y += 12) {
            w.fill_rect(hatch_x + 14, step_y, 62, 4, Color{ .r = 70, .g = 60, .b = 52 });
        }
        // The trapdoor leaf, standing up behind the opening
        w.fill_rect(hatch_x, hatch_y - 44, 90, 44, Color{ .r = 120, .g = 80, .b = 42 });
        w.draw_rect_outline(hatch_x, hatch_y - 44, 90, 44, Color{ .r = 75, .g = 50, .b = 25 });
        w.draw_line(hatch_x + 30, hatch_y - 44, hatch_x + 30, hatch_y, Color{ .r = 75, .g = 50, .b = 25 });
        w.draw_line(hatch_x + 60, hatch_y - 44, hatch_x + 60, hatch_y, Color{ .r = 75, .g = 50, .b = 25 });

        // 5. Mooring post (at TetherCenter)
        const pt_tether = world_to_screen(16, 0, w.width, w.height);
        w.fill_rect(pt_tether.x - 7, pt_tether.y - 20, 14, 38, Color{ .r = 95, .g = 75, .b = 55 });
        w.draw_rect_outline(pt_tether.x - 7, pt_tether.y - 20, 14, 38, Color{ .r = 60, .g = 45, .b = 30 });
        w.draw_circle_outline(pt_tether.x, pt_tether.y - 14, 6, Color{ .r = 180, .g = 180, .b = 190 }); // Iron ring

        // 6. Old anchor (at AnchorMark): ring, stock, shank, and arms; it moves into the rope
        //    line once hauled
        const pt_anchor = world_to_screen(10, 8, w.width, w.height);
        const anchor_draw_x = if (status_of(frame).anchor_moved) pt_anchor.x + 30 else pt_anchor.x;
        const iron = Color{ .r = 95, .g = 70, .b = 55 };
        w.draw_circle_outline(anchor_draw_x, pt_anchor.y - 30, 6, iron);
        w.fill_rect(anchor_draw_x - 22, pt_anchor.y - 22, 44, 5, iron);
        w.fill_rect(anchor_draw_x - 3, pt_anchor.y - 24, 6, 36, iron);
        w.draw_line(anchor_draw_x, pt_anchor.y + 12, anchor_draw_x - 22, pt_anchor.y - 2, iron);
        w.draw_line(anchor_draw_x, pt_anchor.y + 12, anchor_draw_x + 22, pt_anchor.y - 2, iron);
        w.fill_circle(anchor_draw_x - 22, pt_anchor.y - 2, 4, iron);
        w.fill_circle(anchor_draw_x + 22, pt_anchor.y - 2, 4, iron);

        // 7. Cudgel's rope: straight from the post, or wrapped round the anchor once caught
        var donkey_pt: ?Point = null;
        for (frame.entities[0..frame.entity_count]) |e| {
            if (std.mem.eql(u8, e.get_name(), "Cudgel")) {
                donkey_pt = world_to_screen(e.x, e.y, w.width, w.height);
                break;
            }
        }
        if (donkey_pt) |dpt| {
            if (status_of(frame).donkey_tangled) {
                w.draw_line(pt_tether.x, pt_tether.y - 14, anchor_draw_x, pt_anchor.y, Palette.rope_color);
                w.draw_circle_outline(anchor_draw_x, pt_anchor.y, 14, Palette.rope_color);
                w.draw_circle_outline(anchor_draw_x, pt_anchor.y, 18, Palette.rope_color);
                w.draw_line(anchor_draw_x, pt_anchor.y, dpt.x, dpt.y, Palette.rope_color);
                w.draw_text("[ROPE CAUGHT ON ANCHOR!]", anchor_draw_x - 60, pt_anchor.y - 52, 1, Color.status_running);
            } else {
                w.draw_line(pt_tether.x, pt_tether.y - 14, dpt.x, dpt.y, Palette.rope_color);
            }
        }

        // Title
        w.draw_text("LAMP POINT - BRACKWATER HEADLAND", yard_x + 160, yard_y + 16, 2, Color{ .r = 254, .g = 240, .b = 138 });
        w.draw_text("(THE KEEPER'S DONKEY * CELLAR HATCH * OLD ANCHOR)", yard_x + 160, yard_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_wreckers_cellar_scene) {
        // The Wreckers Cellar under Lamp Point (P20-02, D-023, P35-05)
        w.fill_rect(0, 0, w.width, w.height, Palette.cellar_wall);

        const room_x: i32 = 40;
        const room_y: i32 = 110;
        const room_w: i32 = w.width - 80;
        const room_h: i32 = w.height - 210;

        w.fill_rect(room_x, room_y, room_w, room_h, Color{ .r = 28, .g = 25, .b = 24 });
        w.draw_rect_outline(room_x, room_y, room_w, room_h, Color{ .r = 68, .g = 64, .b = 60 });

        // Flagstone floor, gritty with sand
        w.fill_rect(room_x, room_y + room_h - 110, room_w, 110, Color{ .r = 60, .g = 54, .b = 44 });
        var fx: i32 = room_x;
        while (fx < room_x + room_w) : (fx += 80) {
            w.draw_line(fx, room_y + room_h - 110, fx, room_y + room_h, Color{ .r = 40, .g = 36, .b = 30 });
        }

        // Brick vaults
        var ax: i32 = room_x + 160;
        while (ax < room_x + room_w - 100) : (ax += 240) {
            w.fill_rect(ax - 10, room_y + 40, 20, room_h - 150, Color{ .r = 50, .g = 46, .b = 44 });
            w.draw_circle_outline(ax, room_y + 70, 70, Color{ .r = 75, .g = 70, .b = 66 });
        }

        // Two storm lanterns on hooks
        const lamp_l_x = room_x + 100;
        const lamp_r_x = room_x + room_w - 60;
        const lamp_y = room_y + 90;
        w.fill_circle(lamp_l_x, lamp_y, 22, Color{ .r = 245, .g = 158, .b = 11, .a = 70 });
        w.fill_circle(lamp_l_x, lamp_y, 10, Color{ .r = 251, .g = 191, .b = 36 });
        w.draw_rect_outline(lamp_l_x - 8, lamp_y - 12, 16, 24, Color.black);
        w.fill_circle(lamp_r_x, lamp_y, 22, Color{ .r = 245, .g = 158, .b = 11, .a = 70 });
        w.fill_circle(lamp_r_x, lamp_y, 10, Color{ .r = 251, .g = 191, .b = 36 });
        w.draw_rect_outline(lamp_r_x - 8, lamp_y - 12, 16, 24, Color.black);

        // The wreckers' chart scratched on the rear wall: a coastline and its reefs
        const chart_x = room_x + room_w - 320;
        const chart_y = room_y + 50;
        w.fill_rect(chart_x, chart_y, 180, 140, Color{ .r = 70, .g = 64, .b = 58 });
        w.draw_rect_outline(chart_x, chart_y, 180, 140, Color{ .r = 130, .g = 120, .b = 110 });
        w.draw_line(chart_x + 20, chart_y + 30, chart_x + 70, chart_y + 55, Color{ .r = 200, .g = 190, .b = 170 });
        w.draw_line(chart_x + 70, chart_y + 55, chart_x + 110, chart_y + 40, Color{ .r = 200, .g = 190, .b = 170 });
        w.draw_line(chart_x + 110, chart_y + 40, chart_x + 160, chart_y + 70, Color{ .r = 200, .g = 190, .b = 170 });
        w.fill_circle(chart_x + 50, chart_y + 80, 4, Palette.chart_ink);
        w.fill_circle(chart_x + 92, chart_y + 72, 4, Palette.chart_ink);
        w.fill_circle(chart_x + 120, chart_y + 95, 4, Palette.chart_ink);
        w.fill_circle(chart_x + 145, chart_y + 88, 4, Palette.chart_ink);
        w.draw_text("WRECKERS' CHART", chart_x + 20, chart_y + 115, 1, Color{ .r = 254, .g = 240, .b = 138 });

        // The sea chest (at ChestMark world_x = 20), its lid rotted through
        const pt_chest = world_to_screen(20, 0, w.width, w.height);
        const chest_x = pt_chest.x - 60;
        const chest_y = room_y + room_h - 170;
        w.fill_rect(chest_x, chest_y, 120, 60, Color{ .r = 105, .g = 70, .b = 40 });
        w.draw_rect_outline(chest_x, chest_y, 120, 60, Color{ .r = 70, .g = 45, .b = 25 });
        w.fill_rect(chest_x - 4, chest_y - 12, 128, 14, Color{ .r = 85, .g = 58, .b = 34 });
        w.fill_rect(chest_x + 40, chest_y - 12, 30, 8, Color{ .r = 28, .g = 25, .b = 24 });
        w.fill_rect(chest_x + 20, chest_y - 12, 6, 72, Color{ .r = 70, .g = 70, .b = 75 });
        w.fill_rect(chest_x + 94, chest_y - 12, 6, 72, Color{ .r = 70, .g = 70, .b = 75 });
        // The label sat 7 pixels above the band (Q-017, P43-08); higher on the lid it leaves 19.
        w.draw_text("SEA CHEST", chest_x + 24, chest_y + 28, 1, Color{ .r = 254, .g = 240, .b = 138 });

        // Stone steps up to the hatch on the left (at CellarSteps world_x = 4)
        const pt_steps = world_to_screen(4, 0, w.width, w.height);
        const steps_x = pt_steps.x - 30;
        var si: i32 = 0;
        while (si < 6) : (si += 1) {
            const sy = room_y + 60 + si * 36;
            w.fill_rect(steps_x, sy, 60 - si * 4, 14, Color{ .r = 80, .g = 75, .b = 70 });
            w.draw_rect_outline(steps_x, sy, 60 - si * 4, 14, Color{ .r = 110, .g = 105, .b = 100 });
        }
        // Daylight from the open hatch above the top step
        w.fill_rect(steps_x, room_y + 46, 60, 6, Color{ .r = 200, .g = 210, .b = 220 });
        // Under the lowest step. At the room's floor it sat in the message band's rows (D-124).
        w.draw_text("STEPS UP", steps_x - 4, room_y + 60 + 6 * 36 + 10, 1, Color.wp_hover);

        // Title
        w.draw_text("WRECKERS CELLAR - UNDER LAMP POINT", room_x + 16, room_y + 16, 2, Color{ .r = 254, .g = 240, .b = 138 });
        w.draw_text("(REEF CHART ON THE WALL * ROTTED SEA CHEST * STEPS UP TO THE HATCH)", room_x + 16, room_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_tides_past_scene) {
        // The Charter Yard, 1712 (P21-03, D-025, P35-06): the half-built charter house, its
        // hearth, the orange tree on the orchard lawn, and the first Tide Well
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 120, .g = 160, .b = 200 });

        const yard_x: i32 = 40;
        const yard_y: i32 = 110;
        const yard_w: i32 = w.width - 80;
        const yard_h: i32 = w.height - 210;

        // Sky over the new town, then the trodden yard
        w.fill_rect(yard_x, yard_y, yard_w, yard_h, Color{ .r = 150, .g = 190, .b = 225 });
        w.fill_rect(yard_x, yard_y + yard_h - 140, yard_w, 140, Color{ .r = 120, .g = 96, .b = 64 });
        w.draw_rect_outline(yard_x, yard_y, yard_w, yard_h, Color{ .r = 139, .g = 90, .b = 43 });

        // The charter house frame on the left, with its brick hearth and cornerstone
        w.fill_rect(yard_x + 20, yard_y + 50, 200, yard_h - 190, Palette.charter_timber);
        w.draw_rect_outline(yard_x + 20, yard_y + 50, 200, yard_h - 190, Color{ .r = 60, .g = 40, .b = 25 });
        w.draw_line(yard_x + 20, yard_y + 50, yard_x + 120, yard_y + 10, Palette.charter_timber);
        w.draw_line(yard_x + 220, yard_y + 50, yard_x + 120, yard_y + 10, Palette.charter_timber);
        w.fill_rect(yard_x + 40, yard_y + yard_h - 260, 90, 120, Palette.charter_brick);
        w.fill_rect(yard_x + 60, yard_y + yard_h - 200, 50, 60, Color.black);
        w.fill_circle(yard_x + 85, yard_y + yard_h - 160, 12, Color{ .r = 245, .g = 158, .b = 11 });
        w.fill_rect(yard_x + 150, yard_y + yard_h - 190, 50, 40, Color{ .r = 170, .g = 160, .b = 145 });
        w.draw_text("1712", yard_x + 158, yard_y + yard_h - 176, 1, Color.black);

        // Title
        w.draw_text("THE CHARTER YARD - 1712", yard_x + 240, yard_y + 16, 2, Color{ .r = 254, .g = 240, .b = 138 });
        w.draw_text("(OSSIE * FOUNDER GALE * WIDOW FENN * CORNERSTONE BOX)", yard_x + 240, yard_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_tides_present_scene) {
        // Brine's Boarding House, 1912 (P21-03, D-025, P35-06): the front hall, its desk, the
        // handbill by the door, and the Tide Well set into the floor
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 20, .g = 30, .b = 40 });

        const hall_x: i32 = 40;
        const hall_y: i32 = 110;
        const hall_w: i32 = w.width - 80;
        const hall_h: i32 = w.height - 210;

        // Striped wallpaper over a wainscot, and a boarded floor
        w.fill_rect(hall_x, hall_y, hall_w, hall_h, Palette.boarding_wallpaper);
        w.draw_rect_outline(hall_x, hall_y, hall_w, hall_h, Color{ .r = 120, .g = 90, .b = 60 });
        var stripe_x: i32 = hall_x;
        while (stripe_x < hall_x + hall_w) : (stripe_x += 36) {
            w.draw_line(stripe_x, hall_y, stripe_x, hall_y + hall_h - 100, Color{ .r = 34, .g = 98, .b = 80 });
        }
        w.fill_rect(hall_x, hall_y + hall_h - 160, hall_w, 60, Color{ .r = 92, .g = 58, .b = 38 });
        w.fill_rect(hall_x, hall_y + hall_h - 100, hall_w, 100, Color{ .r = 110, .g = 75, .b = 45 });
        var board_x: i32 = hall_x;
        while (board_x < hall_x + hall_w) : (board_x += 70) {
            w.draw_line(board_x, hall_y + hall_h - 100, board_x, hall_y + hall_h, Color{ .r = 80, .g = 52, .b = 30 });
        }

        // The front desk with its bell and ledger
        const desk_x = hall_x + 80;
        const desk_y = hall_y + hall_h - 160;
        w.fill_rect(desk_x, desk_y, 160, 70, Color{ .r = 120, .g = 53, .b = 15 });
        w.draw_rect_outline(desk_x, desk_y, 160, 70, Color{ .r = 180, .g = 83, .b = 9 });
        w.fill_circle(desk_x + 40, desk_y - 6, 6, Color{ .r = 250, .g = 204, .b = 21 });
        w.fill_rect(desk_x + 80, desk_y - 8, 40, 8, Color{ .r = 230, .g = 220, .b = 200 });
        w.draw_text("FRONT DESK", desk_x + 30, desk_y + 25, 1, Color{ .r = 254, .g = 240, .b = 138 });

        // Admiral Squall's handbill by the door: a white gull on blue
        const bill_x = desk_x + 200;
        const bill_y = hall_y + 60;
        w.fill_rect(bill_x, bill_y, 60, 80, Palette.flock_blue);
        w.draw_rect_outline(bill_x, bill_y, 60, 80, Palette.gull_white);
        draw_gull_mark(w, bill_x + 30, bill_y + 34);
        w.draw_text("VOTE SQUALL", bill_x - 4, bill_y + 66, 1, Palette.gull_white);

        // Title
        w.draw_text("BRINE'S BOARDING HOUSE - 1912", hall_x + 16, hall_y + 16, 2, Color{ .r = 254, .g = 240, .b = 138 });
        w.draw_text("(NELL * DOCTOR BRINE * TIDE WELL * CORNERSTONE BOX)", hall_x + 16, hall_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_tides_future_scene) {
        // The Gull Roost, 2112 (P21-03, D-025, P35-06): drowned Brackwater's rooftops, the
        // flock's checkpoint, the giant orange tree, and the last Tide Well
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 15, .g = 20, .b = 30 });

        const roost_x: i32 = 40;
        const roost_y: i32 = 110;
        const roost_w: i32 = w.width - 80;
        const roost_h: i32 = w.height - 210;

        // Grey sky over the flooded town, then slate roofs
        w.fill_rect(roost_x, roost_y, roost_w, roost_h, Color{ .r = 120, .g = 130, .b = 140 });
        w.fill_rect(roost_x, roost_y + roost_h - 200, roost_w, 60, Color{ .r = 52, .g = 92, .b = 120 });
        w.fill_rect(roost_x, roost_y + roost_h - 140, roost_w, 140, Palette.roost_slate);
        w.draw_rect_outline(roost_x, roost_y, roost_w, roost_h, Color{ .r = 71, .g = 85, .b = 105 });
        var gx: i32 = roost_x + 260;
        while (gx < roost_x + roost_w - 60) : (gx += 150) {
            draw_gull_mark(w, gx, roost_y + 80 + @mod(gx, 40));
        }

        // The flock's banner on the roost wall
        const banner_x = roost_x + roost_w - 240;
        w.fill_rect(banner_x, roost_y + 60, 120, roost_h - 210, Palette.flock_blue);
        w.draw_rect_outline(banner_x, roost_y + 60, 120, roost_h - 210, Palette.gull_white);
        draw_gull_mark(w, banner_x + 60, roost_y + 120);
        w.draw_text("THE FLOCK", banner_x + 26, roost_y + roost_h - 170, 1, Palette.gull_white);

        // The checkpoint: a striped barrier pole
        var bar_x: i32 = roost_x + 170;
        var stripe: usize = 0;
        while (bar_x < roost_x + 330) : ({
            bar_x += 20;
            stripe += 1;
        }) {
            w.fill_rect(bar_x, roost_y + roost_h - 170, 20, 10, if (stripe % 2 == 0) Color{ .r = 244, .g = 63, .b = 94 } else Palette.gull_white);
        }

        // Roof gutter and flagpole, clear of the title; Widow Fenn's banner flies once sewn
        w.fill_rect(roost_x + 380, roost_y + 70, 120, 10, Color{ .r = 180, .g = 110, .b = 60 });
        w.draw_line(roost_x + 440, roost_y + 70, roost_x + 440, roost_y + 20, Color.white);
        if (status_of(frame).tides_banner_sewn) {
            w.fill_rect(roost_x + 440, roost_y + 20, 40, 24, Palette.flock_blue);
            draw_gull_mark(w, roost_x + 460, roost_y + 32);
            w.draw_text("[GULL BANNER FLYING]", roost_x + 400, roost_y + 6, 1, Palette.gull_white);
        }

        // Title
        w.draw_text("THE GULL ROOST - 2112", roost_x + 16, roost_y + 16, 2, Color{ .r = 254, .g = 240, .b = 138 });
        w.draw_text("(JUNO * ADMIRAL SQUALL * THE FLOCK'S CHECKPOINT)", roost_x + 16, roost_y + 36, 1, Color.hud_subtext);
    } else if (sc.is_weathercock_attic_scene) {
        // Wren's Attic under the eaves, the night the weathercock falls (P35-07)
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 14, .g = 16, .b = 24 });

        const at_x: i32 = 40;
        const at_y: i32 = 110;
        const at_w: i32 = w.width - 80;
        const at_h: i32 = w.height - 210;
        const roof_c = Color{ .r = 70, .g = 50, .b = 36 };

        // Lime-washed walls under a pitched roof
        w.fill_rect(at_x, at_y, at_w, at_h, Color{ .r = 52, .g = 50, .b = 48 });
        w.draw_rect_outline(at_x, at_y, at_w, at_h, Color{ .r = 90, .g = 80, .b = 70 });
        const ridge_x = at_x + @divTrunc(at_w, 2);
        w.draw_line(at_x, at_y + 120, ridge_x, at_y, roof_c);
        w.draw_line(ridge_x, at_y, at_x + at_w, at_y + 120, roof_c);
        var rafter: i32 = 1;
        while (rafter < 6) : (rafter += 1) {
            const rx = at_x + @divTrunc(at_w * rafter, 6);
            w.draw_line(rx, at_y, rx, at_y + 120, roof_c);
        }

        // Floorboards
        w.fill_rect(at_x, at_y + at_h - 110, at_w, 110, Color{ .r = 58, .g = 42, .b = 30 });
        var plank_x: i32 = at_x;
        while (plank_x < at_x + at_w) : (plank_x += 60) {
            w.draw_line(plank_x, at_y + at_h - 110, plank_x, at_y + at_h, Color{ .r = 36, .g = 26, .b = 18 });
        }

        // Dormer window onto the harbour lights
        const dw_x = at_x + at_w - 240;
        const dw_y = at_y + 140;
        w.fill_rect(dw_x, dw_y, 140, 100, Color{ .r = 18, .g = 28, .b = 48 });
        w.draw_rect_outline(dw_x, dw_y, 140, 100, Color{ .r = 150, .g = 140, .b = 120 });
        w.draw_line(dw_x + 70, dw_y, dw_x + 70, dw_y + 100, Color{ .r = 150, .g = 140, .b = 120 });
        w.fill_circle(dw_x + 30, dw_y + 70, 3, Color{ .r = 250, .g = 204, .b = 21 });
        w.fill_circle(dw_x + 110, dw_y + 76, 3, Color{ .r = 250, .g = 204, .b = 21 });

        // Wren's cot
        w.fill_rect(at_x + 30, at_y + at_h - 160, 150, 60, Color{ .r = 64, .g = 48, .b = 36 });
        w.fill_rect(at_x + 36, at_y + at_h - 152, 138, 40, Color{ .r = 120, .g = 104, .b = 80 });
        w.fill_rect(at_x + 40, at_y + at_h - 168, 46, 20, Color{ .r = 214, .g = 208, .b = 194 });

        // Broken roof where the weathercock came through, while the borrowed month lasts
        if (status_of(frame).branch_active) {
            const hole_x = at_x + 210;
            w.fill_circle(hole_x, at_y + 70, 40, Color{ .r = 8, .g = 10, .b = 18 });
            w.draw_circle_outline(hole_x, at_y + 70, 42, Palette.branch_glow);
            w.draw_line(hole_x - 36, at_y + 60, hole_x + 30, at_y + 92, roof_c);
            w.draw_line(hole_x - 20, at_y + 40, hole_x + 38, at_y + 58, roof_c);
        }

        w.draw_text("WREN'S ATTIC - THE NIGHT THE WEATHERCOCK FELL", at_x + 16, at_y + 16, 2, Color{ .r = 236, .g = 228, .b = 210 });
        w.draw_text("(WREN * PILOT ASHE'S ECHO * WRITING DESK * THE FALLEN WEATHERCOCK)", at_x + 16, at_y + 36, 1, Palette.branch_glow);
    } else if (sc.is_weathercock_customs_scene) {
        // The Customs House counting floor and its sluice (P35-07)
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 18, .g = 20, .b = 24 });

        const ch_x: i32 = 40;
        const ch_y: i32 = 110;
        const ch_w: i32 = w.width - 80;
        const ch_h: i32 = w.height - 210;

        // Panelled walls
        w.fill_rect(ch_x, ch_y, ch_w, ch_h, Color{ .r = 64, .g = 52, .b = 40 });
        w.draw_rect_outline(ch_x, ch_y, ch_w, ch_h, Color{ .r = 110, .g = 90, .b = 64 });

        // Flagstone counting floor
        w.fill_rect(ch_x, ch_y + ch_h - 110, ch_w, 110, Color{ .r = 72, .g = 74, .b = 78 });
        var flag_x: i32 = ch_x;
        while (flag_x < ch_x + ch_w) : (flag_x += 80) {
            w.draw_line(flag_x, ch_y + ch_h - 110, flag_x, ch_y + ch_h, Color{ .r = 50, .g = 52, .b = 56 });
        }
        w.draw_line(ch_x, ch_y + ch_h - 55, ch_x + ch_w, ch_y + ch_h - 55, Color{ .r = 50, .g = 52, .b = 56 });

        // Ledger shelves along the back wall
        var shelf_x: i32 = ch_x + 30;
        while (shelf_x < ch_x + 330) : (shelf_x += 100) {
            w.fill_rect(shelf_x, ch_y + 60, 90, ch_h - 180, Color{ .r = 44, .g = 32, .b = 22 });
            var row: i32 = 0;
            while (row < 4) : (row += 1) {
                const ry = ch_y + 70 + row * 34;
                w.draw_line(shelf_x, ry + 26, shelf_x + 90, ry + 26, Color{ .r = 90, .g = 70, .b = 46 });
                var spine: i32 = 0;
                while (spine < 6) : (spine += 1) {
                    const tone: u8 = @intCast(80 + @mod(spine * 37 + row * 23, 90));
                    w.fill_rect(shelf_x + 4 + spine * 14, ry + 4, 11, 22, Color{ .r = tone, .g = 40, .b = 30 });
                }
            }
        }

        // The sluice: a wheel on an iron gate in the low corner
        const sl_x = ch_x + ch_w - 180;
        const sl_y = ch_y + ch_h - 200;
        w.fill_rect(sl_x, sl_y, 110, 90, Color{ .r = 52, .g = 58, .b = 64 });
        w.draw_rect_outline(sl_x, sl_y, 110, 90, Color{ .r = 120, .g = 130, .b = 140 });
        w.draw_circle_outline(sl_x + 55, sl_y + 40, 26, Color{ .r = 160, .g = 110, .b = 60 });
        w.draw_line(sl_x + 29, sl_y + 40, sl_x + 81, sl_y + 40, Color{ .r = 160, .g = 110, .b = 60 });
        w.draw_line(sl_x + 55, sl_y + 14, sl_x + 55, sl_y + 66, Color{ .r = 160, .g = 110, .b = 60 });

        // A brass sign over the counting floor
        const sign_w: i32 = 300;
        const sign_x = ch_x + @divTrunc(ch_w - sign_w, 2);
        w.fill_rect(sign_x, ch_y + 10, sign_w, 26, Color{ .r = 40, .g = 30, .b = 20 });
        w.draw_rect_outline(sign_x, ch_y + 10, sign_w, 26, Color{ .r = 214, .g = 170, .b = 80 });
        w.draw_text("BRACKWATER CUSTOMS - ALL DUTY PAYABLE HERE", sign_x + 12, ch_y + 18, 1, Color{ .r = 240, .g = 214, .b = 140 });

        // The tide across the floor once the sluice opens
        if (status_of(frame).weathercock_flooded) {
            w.fill_rect(ch_x, ch_y + ch_h - 40, ch_w, 40, Color{ .r = 56, .g = 120, .b = 140, .a = 160 });
            w.draw_line(ch_x, ch_y + ch_h - 40, ch_x + ch_w, ch_y + ch_h - 40, Color{ .r = 200, .g = 230, .b = 236 });
            w.draw_text("[SLUICE OPEN - THE CUSTOMS HOUSE IS FLOODED]", ch_x + 30, ch_y + ch_h - 28, 1, Color.white);
        }

        w.draw_text("THE CUSTOMS HOUSE - COUNTING FLOOR", ch_x + 16, ch_y + 16, 2, Color{ .r = 236, .g = 228, .b = 210 });
        w.draw_text("(WREN * PELL * LEDGERS * THE SLUICE AND ITS CRANK)", ch_x + 16, ch_y + 36, 1, Palette.branch_glow);
    } else if (sc.is_weathercock_hill_scene) {
        // Beacon Hill above Brackwater, with the fog whirl at the crest (P35-07)
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 12, .g = 14, .b = 20 });

        const bh_x: i32 = 40;
        const bh_y: i32 = 110;
        const bh_w: i32 = w.width - 80;
        const bh_h: i32 = w.height - 210;

        // Night sky and the hill
        w.fill_rect(bh_x, bh_y, bh_w, bh_h, Color{ .r = 26, .g = 30, .b = 42 });
        w.draw_rect_outline(bh_x, bh_y, bh_w, bh_h, Color{ .r = 80, .g = 90, .b = 110 });
        w.fill_rect(bh_x, bh_y + bh_h - 90, bh_w, 90, Color{ .r = 34, .g = 46, .b = 34 });

        // Brackwater's roofs and lights far below
        var roof_x: i32 = bh_x + 20;
        while (roof_x < bh_x + bh_w - 40) : (roof_x += 70) {
            w.fill_rect(roof_x, bh_y + bh_h - 110, 50, 20, Color{ .r = 40, .g = 44, .b = 56 });
            w.fill_circle(roof_x + 25, bh_y + bh_h - 100, 2, Color{ .r = 250, .g = 204, .b = 21 });
        }

        // The fog whirl over the crest: grey rings turning on themselves
        const fw_cx = bh_x + @divTrunc(bh_w, 2);
        const fw_cy = bh_y + 90;
        w.fill_circle(fw_cx, fw_cy, 64, Color{ .r = 70, .g = 76, .b = 88, .a = 170 });
        w.fill_circle(fw_cx, fw_cy, 44, Color{ .r = 110, .g = 116, .b = 128, .a = 190 });
        w.fill_circle(fw_cx, fw_cy, 24, Color{ .r = 160, .g = 166, .b = 176, .a = 210 });
        w.fill_circle(fw_cx, fw_cy, 10, Palette.branch_core);
        w.draw_circle_outline(fw_cx, fw_cy, 76, Palette.branch_glow);
        w.draw_circle_outline(fw_cx, fw_cy, 92, Color{ .r = 120, .g = 130, .b = 150 });

        // The weather station's mast with its cups
        w.draw_line(bh_x + 90, bh_y + bh_h - 170, bh_x + 90, bh_y + bh_h - 40, Color{ .r = 90, .g = 84, .b = 76 });
        w.draw_line(bh_x + 70, bh_y + bh_h - 170, bh_x + 110, bh_y + bh_h - 170, Color{ .r = 90, .g = 84, .b = 76 });
        w.fill_circle(bh_x + 70, bh_y + bh_h - 170, 5, Color{ .r = 170, .g = 120, .b = 70 });
        w.fill_circle(bh_x + 110, bh_y + bh_h - 170, 5, Color{ .r = 170, .g = 120, .b = 70 });

        w.draw_text("BEACON HILL - ABOVE BRACKWATER, MIDNIGHT", bh_x + 16, bh_y + 16, 2, Color{ .r = 236, .g = 228, .b = 210 });
        w.draw_text("(HESTER QUILL * THE POST BOX * THE FOG WHIRL AT THE CREST)", bh_x + 16, bh_y + 36, 1, Palette.branch_glow);
    } else {
        // 1. Clear background
        w.fill_rect(0, 0, w.width, w.height, Palette.tavern_bg);

        // 2. Render Rooms (Tavern Hall & Wine Cellar side-by-side)
        const tavern_rect_x = 100;
        const tavern_rect_y = 120;
        const tavern_rect_w = 480;
        const tavern_rect_h = 320;
        w.fill_rect(tavern_rect_x, tavern_rect_y, tavern_rect_w, tavern_rect_h, Palette.tavern_room);
        w.draw_rect_outline(tavern_rect_x, tavern_rect_y, tavern_rect_w, tavern_rect_h, Color.panel_border);
        w.draw_text("TAVERN - COMMON ROOM", tavern_rect_x + 16, tavern_rect_y + 16, 2, Color.hud_subtext);

        const cellar_rect_x = 600;
        const cellar_rect_y = 120;
        const cellar_rect_w = 260;
        const cellar_rect_h = 320;
        w.fill_rect(cellar_rect_x, cellar_rect_y, cellar_rect_w, cellar_rect_h, Palette.cellar_room);
        w.draw_rect_outline(cellar_rect_x, cellar_rect_y, cellar_rect_w, cellar_rect_h, Palette.cellar_border);
        w.draw_text("WINE CELLAR", cellar_rect_x + 16, cellar_rect_y + 16, 2, Color.hud_subtext);
    }
    return true;
}

fn render_bell_tower(w: *Canvas, frame: *const RenderFrame, belfry: bool) void {
        const stone = Color{ .r = 52, .g = 50, .b = 60 };
        const stone_dark = Color{ .r = 34, .g = 33, .b = 42 };
        const mortar = Color{ .r = 70, .g = 68, .b = 78 };
        const iron = Color{ .r = 88, .g = 92, .b = 100 };
        const ember = Color{ .r = 249, .g = 115, .b = 22 };
        const flame = Color{ .r = 253, .g = 224, .b = 71 };
        const bronze = Color{ .r = 180, .g = 130, .b = 60 };
        const rx: i32 = 40;
        const ry: i32 = 110;
        const rw: i32 = w.width - 80;
        const rh: i32 = w.height - 220;

        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 14, .g = 14, .b = 22 });
        w.fill_rect(rx, ry, rw, rh, stone);

        if (belfry) {
            // Night sky through three open arches
            var a: i32 = 0;
            while (a < 3) : (a += 1) {
                const ax = rx + 120 + a * 340;
                // Arch top stays inside the room rectangle (circle top = ry + 10)
                w.fill_rect(ax, ry + 110, 200, 120, Color{ .r = 22, .g = 30, .b = 64 });
                w.fill_circle(ax + 100, ry + 110, 100, Color{ .r = 22, .g = 30, .b = 64 });
                w.fill_circle(ax + 40 + a * 50, ry + 90, 2, Color.white);
                w.fill_circle(ax + 150 - a * 30, ry + 140, 1, Color.white);
            }
        }

        // Stone courses
        var y: i32 = ry + 30;
        while (y < ry + rh) : (y += 34) {
            w.draw_line(rx, y, rx + rw, y, mortar);
        }
        const floor = world_to_screen(0, 8, w.width, w.height);
        w.fill_rect(rx, floor.y, rw, ry + rh - floor.y, stone_dark);
        w.draw_line(rx, floor.y, rx + rw, floor.y, mortar);
        w.draw_rect_outline(rx, ry, rw, rh, mortar);

        if (!belfry) {
            // Doorway arch
            const door = world_to_screen(1, 0, w.width, w.height);
            w.fill_rect(door.x - 30, door.y - 70, 60, floor.y - door.y + 70, Color{ .r = 20, .g = 24, .b = 40 });
            w.fill_circle(door.x, door.y - 70, 30, Color{ .r = 20, .g = 24, .b = 40 });

            // Lantern: always lit, its flame the first teacher
            const lan = world_to_screen(4, -6, w.width, w.height);
            w.draw_line(lan.x, lan.y - 30, lan.x, lan.y - 12, iron);
            w.fill_rect(lan.x - 9, lan.y - 12, 18, 24, iron);
            w.fill_rect(lan.x - 6, lan.y - 9, 12, 18, Color{ .r = 120, .g = 70, .b = 20 });
            w.fill_circle(lan.x, lan.y + 1, 4, flame);

            // Brazier: cold coals or a fire whose glow climbs the wall
            const br = world_to_screen(13, -1, w.width, w.height);
            if (status_of(frame).bell_brazier_lit) {
                w.fill_circle(br.x, br.y - 20, 60, Color{ .r = 120, .g = 60, .b = 20, .a = 70 });
            }
            w.fill_rect(br.x - 30, br.y, 60, 12, iron);
            w.draw_line(br.x - 20, br.y + 12, br.x - 26, floor.y, iron);
            w.draw_line(br.x + 20, br.y + 12, br.x + 26, floor.y, iron);
            if (status_of(frame).bell_brazier_lit) {
                w.fill_circle(br.x - 12, br.y - 8, 10, ember);
                w.fill_circle(br.x + 10, br.y - 10, 12, ember);
                w.fill_circle(br.x, br.y - 20, 9, flame);
            } else {
                w.fill_circle(br.x - 10, br.y - 2, 6, Color{ .r = 60, .g = 55, .b = 55 });
                w.fill_circle(br.x + 8, br.y - 3, 7, Color{ .r = 50, .g = 48, .b = 48 });
            }

            // Iron gate wound with ivy
            const gate = world_to_screen(24, -8, w.width, w.height);
            var bar: i32 = -36;
            while (bar <= 36) : (bar += 12) {
                w.draw_line(gate.x + bar, gate.y - 40, gate.x + bar, floor.y, iron);
            }
            w.draw_line(gate.x - 40, gate.y - 40, gate.x + 40, gate.y - 40, iron);
            const leaf = Color{ .r = 52, .g = 130, .b = 60 };
            var v: i32 = 0;
            while (v < 8) : (v += 1) {
                const vy = gate.y - 36 + v * 18;
                const vx = gate.x + (if (@mod(v, 2) == 0) @as(i32, -20) else 20);
                w.draw_line(gate.x, vy, vx, vy + 9, leaf);
                w.fill_circle(vx, vy + 9, 4, leaf);
            }

            // Stairwell: black until the brazier lights it
            const st = world_to_screen(36, -6, w.width, w.height);
            w.fill_rect(st.x - 40, st.y - 50, 80, floor.y - st.y + 50, Color{ .r = 8, .g = 8, .b = 12 });
            if (status_of(frame).bell_brazier_lit) {
                var step: i32 = 0;
                while (step < 6) : (step += 1) {
                    const sy = floor.y - 12 - step * 16;
                    w.fill_rect(st.x - 34 + step * 4, sy, 60 - step * 6, 6, Color{ .r = 110, .g = 80, .b = 50 });
                }
            }

            w.draw_text("BELL TOWER - BASE", rx + 16, ry + 16, 2, Color{ .r = 254, .g = 240, .b = 138 });
            w.draw_text("(LANTERN * BRAZIER * IVY GATE * STAIRWELL)", rx + 16, ry + 36, 1, Color.hud_subtext);
        } else {
            // Great bell on its beam; motion arcs while it rings
            const bell = world_to_screen(21, -10, w.width, w.height);
            w.fill_rect(bell.x - 90, bell.y - 60, 180, 10, Color{ .r = 90, .g = 60, .b = 35 });
            const sway: i32 = if (status_of(frame).bell_ringing) 12 else 0;
            const bx = bell.x + sway;
            w.draw_line(bell.x, bell.y - 50, bx, bell.y - 34, iron);
            var row: i32 = 0;
            while (row < 50) : (row += 2) {
                const half = 18 + @divTrunc(row * 22, 50);
                w.draw_line(bx - half, bell.y - 34 + row, bx + half, bell.y - 34 + row, bronze);
            }
            w.fill_rect(bx - 44, bell.y + 16, 88, 6, Color{ .r = 150, .g = 105, .b = 45 });
            w.fill_circle(bx, bell.y + 26, 6, Color{ .r = 120, .g = 85, .b = 40 });
            if (status_of(frame).bell_ringing) {
                var arc: i32 = 0;
                while (arc < 3) : (arc += 1) {
                    w.draw_circle_outline(bx, bell.y, 70 + arc * 18, Color{ .r = 253, .g = 224, .b = 71, .a = 120 });
                }
            }

            // Chain wound around the clapper, or lying slack on the boards
            const ch = world_to_screen(16, -2, w.width, w.height);
            if (!status_of(frame).bell_chain_loosed) {
                var link: i32 = 0;
                while (link < 7) : (link += 1) {
                    const lx = bx - 40 + link * 14;
                    w.draw_circle_outline(lx, bell.y + 26 + @mod(link, 2) * 6, 6, iron);
                }
                w.draw_line(bx + 44, bell.y + 30, ch.x + 40, floor.y, iron);
            } else {
                var link: i32 = 0;
                while (link < 8) : (link += 1) {
                    w.draw_circle_outline(ch.x - 50 + link * 12, floor.y - 6, 5, iron);
                }
            }

            // Tuning fork: hidden under the chain, glinting once freed, gone when taken
            if (status_of(frame).bell_chain_loosed and !status_of(frame).bell_fork_taken) {
                const fk = world_to_screen(10, 3, w.width, w.height);
                w.draw_line(fk.x, fk.y + 8, fk.x, fk.y - 4, bronze);
                w.draw_line(fk.x - 4, fk.y - 4, fk.x - 4, fk.y - 16, bronze);
                w.draw_line(fk.x + 4, fk.y - 4, fk.x + 4, fk.y - 16, bronze);
                w.draw_line(fk.x - 4, fk.y - 4, fk.x + 4, fk.y - 4, bronze);
                w.fill_circle(fk.x + 7, fk.y - 18, 2, Color.white);
            }

            // Beacon basket on the parapet
            const bc = world_to_screen(36, -8, w.width, w.height);
            if (status_of(frame).bell_beacon_lit) {
                w.fill_circle(bc.x, bc.y - 16, 70, Color{ .r = 120, .g = 60, .b = 20, .a = 70 });
            }
            w.draw_line(bc.x, bc.y + 14, bc.x, floor.y, iron);
            w.fill_rect(bc.x - 24, bc.y, 48, 14, iron);
            w.draw_line(bc.x - 24, bc.y, bc.x - 30, bc.y - 10, iron);
            w.draw_line(bc.x + 24, bc.y, bc.x + 30, bc.y - 10, iron);
            if (status_of(frame).bell_beacon_lit) {
                w.fill_circle(bc.x - 8, bc.y - 6, 10, ember);
                w.fill_circle(bc.x + 8, bc.y - 8, 11, ember);
                w.fill_circle(bc.x, bc.y - 22, 9, flame);
            }

            w.draw_text("BELL TOWER - BELFRY", rx + 16, ry + 16, 2, Color{ .r = 254, .g = 240, .b = 138 });
            w.draw_text("(GREAT BELL * IRON CHAIN * BEACON)", rx + 16, ry + 36, 1, Color.hud_subtext);
        }
}

fn prop(w: *Canvas, frame: *const RenderFrame, view: r.PropView) bool {
    const sc = detect(frame);
    const hs = view.hotspot;
    const pt = view.pos;
    const name = hs.get_name();
    // Redrawn scenes carry their static props inside the pixel-art backdrop and dynamic props
    // in script sprites (D-232); skip fallback shapes here while keeping hotspots clickable.
    if (sc.is_gallery_scene or sc.is_word_foundry_scene or sc.is_cinder_table_scene or
        sc.is_saltmarket_scene or sc.is_grog_scene or sc.is_tavern_scene or
        sc.is_village_scene or sc.is_observatory_scene or sc.is_spitting_scene or
        sc.is_lamp_point_scene or sc.is_wreckers_cellar_scene)
    {
        return true;
    }
    if (sc.is_tides_past_scene or sc.is_tides_present_scene or sc.is_tides_future_scene) {
        if (tides_prop(w, frame, name, pt)) return true;
    }
    if (std.mem.indexOf(u8, name, "Fire") != null or std.mem.indexOf(u8, name, "Hearth") != null) {
        // Stone fireplace & fire glow
        w.fill_rect(pt.x - 22, pt.y - 24, 44, 48, Color{ .r = 55, .g = 45, .b = 40 });
        w.draw_rect_outline(pt.x - 22, pt.y - 24, 44, 48, Color{ .r = 85, .g = 70, .b = 60 });
        w.fill_rect(pt.x - 14, pt.y - 10, 28, 30, Color{ .r = 25, .g = 18, .b = 16 });
        w.fill_circle(pt.x, pt.y + 4, 10, Color{ .r = 239, .g = 68, .b = 68 });
        w.fill_circle(pt.x, pt.y + 2, 6, Color{ .r = 245, .g = 158, .b = 11 });
    } else if (std.mem.indexOf(u8, name, "Bar") != null or std.mem.indexOf(u8, name, "Counter") != null) {
        // Polished tavern counter
        w.fill_rect(pt.x - 28, pt.y - 14, 56, 28, Color{ .r = 110, .g = 50, .b = 18 });
        w.draw_rect_outline(pt.x - 28, pt.y - 14, 56, 28, Color{ .r = 145, .g = 75, .b = 30 });
        w.fill_rect(pt.x - 26, pt.y - 12, 52, 4, Color{ .r = 180, .g = 83, .b = 9 });
    } else if (std.mem.indexOf(u8, name, "Cask") != null or std.mem.indexOf(u8, name, "Barrel") != null) {
        // Vintage wine cask
        w.fill_rect(pt.x - 18, pt.y - 22, 36, 44, Color{ .r = 69, .g = 26, .b = 3 });
        w.draw_rect_outline(pt.x - 18, pt.y - 22, 36, 44, Color{ .r = 120, .g = 53, .b = 15 });
        w.draw_line(pt.x - 18, pt.y - 10, pt.x + 18, pt.y - 10, Color{ .r = 140, .g = 140, .b = 150 });
        w.draw_line(pt.x - 18, pt.y + 10, pt.x + 18, pt.y + 10, Color{ .r = 140, .g = 140, .b = 150 });
    } else if (std.mem.indexOf(u8, name, "Peg") != null or std.mem.indexOf(u8, name, "Flag") != null) {
        // Pip-Spitting Green distance pegs (P10-03, D-012, P35-03). Any prop named "...Flag..."
        // still draws this marker too, as it did before the rename: the three-era proof's flag
        // prop relies on it until P35-06 gives that proof its own art.
        const flag_x = if (status_of(frame).pegs_tampered) pt.x - 70 else pt.x;
        w.fill_rect(flag_x - 2, pt.y - 32, 4, 40, Color{ .r = 217, .g = 119, .b = 6 });
        const fcol = if (status_of(frame).pegs_tampered) Palette.flag_tampered else Palette.flag_color;
        w.fill_rect(flag_x + 2, pt.y - 32, 28, 18, fcol);
        w.draw_line(flag_x + 2, pt.y - 14, flag_x + 30, pt.y - 32, Color.white);

        if (status_of(frame).pegs_tampered) {
            w.draw_rect_outline(pt.x - 1, pt.y - 30, 2, 38, Color.hud_subtext);
            w.draw_text("[MOVED!]", flag_x - 20, pt.y + 14, 2, Palette.flag_tampered);
        } else {
            if (std.mem.indexOf(u8, name, "Peg") != null) {
                w.draw_text("Pegs", flag_x - 12, pt.y + 14, 2, Color.hud_text);
            } else {
                w.draw_text("Flags", flag_x - 14, pt.y + 14, 2, Color.hud_text);
            }
        }
    } else if (std.mem.indexOf(u8, name, "Fence") != null or std.mem.indexOf(u8, name, "Hole") != null or
        std.mem.indexOf(u8, name, "Gap") != null)
    {
        // The gap under the net-loft gate (P14-02, D-016, P35-04)
        w.fill_rect(pt.x - 20, pt.y - 16, 40, 32, Palette.garden_fence);
        w.fill_rect(pt.x - 12, pt.y - 4, 24, 20, Color.black);
        if (status_of(frame).gap_taped) {
            w.fill_rect(pt.x - 14, pt.y + 4, 28, 6, Color{ .r = 254, .g = 243, .b = 199 });
        }
    } else if (std.mem.indexOf(u8, name, "Door") != null) {
        // Captain Rook's door (P14-02, D-016, P35-04)
        w.fill_rect(pt.x - 16, pt.y - 24, 32, 48, Palette.hotel_door);
        w.draw_rect_outline(pt.x - 16, pt.y - 24, 32, 48, Color{ .r = 180, .g = 120, .b = 50 });
    } else if (std.mem.indexOf(u8, name, "Desk") != null or std.mem.indexOf(u8, name, "Wash") != null) {
        // Tamsin's washstand (P14-02, D-016, P35-04)
        w.fill_rect(pt.x - 22, pt.y - 12, 44, 24, Palette.hotel_wainscot);
        w.draw_rect_outline(pt.x - 22, pt.y - 12, 44, 24, Color{ .r = 140, .g = 80, .b = 40 });
    } else if (std.mem.indexOf(u8, name, "Barrel") != null or std.mem.indexOf(u8, name, "Shrub") != null or
        std.mem.indexOf(u8, name, "Bench") != null)
    {
        // Rain barrel on its bench (P14-02, D-016, P35-04)
        w.fill_rect(pt.x - 12, pt.y - 18, 24, 26, Color{ .r = 120, .g = 80, .b = 50 }); // Staves
        w.fill_rect(pt.x - 12, pt.y - 12, 24, 3, Color{ .r = 70, .g = 70, .b = 75 }); // Iron hoop
        w.fill_rect(pt.x - 12, pt.y, 24, 3, Color{ .r = 70, .g = 70, .b = 75 });
        w.fill_rect(pt.x - 10, pt.y - 18, 20, 3, Color{ .r = 56, .g = 189, .b = 248 }); // Water
        w.fill_rect(pt.x - 18, pt.y + 8, 36, 8, Color{ .r = 120, .g = 80, .b = 50 }); // Bench
    } else if (std.mem.indexOf(u8, name, "Packet") != null) {
        // The packet boat (P14-02, D-016, P35-04)
        w.fill_rect(pt.x - 22, pt.y, 44, 12, Palette.boat_red);
        w.fill_rect(pt.x - 1, pt.y - 26, 3, 26, Color{ .r = 120, .g = 80, .b = 50 });
        w.fill_rect(pt.x + 3, pt.y - 22, 14, 18, Color{ .r = 240, .g = 235, .b = 220 });
    } else if (std.mem.indexOf(u8, name, "Anchor") != null) {
        // Old anchor (P20-02, D-023, P35-05)
        const px = if (status_of(frame).anchor_moved) pt.x + 25 else pt.x;
        const iron = Color{ .r = 95, .g = 70, .b = 55 };
        w.fill_rect(px - 14, pt.y - 16, 28, 4, iron);
        w.fill_rect(px - 2, pt.y - 18, 4, 26, iron);
        w.draw_line(px, pt.y + 8, px - 14, pt.y - 2, iron);
        w.draw_line(px, pt.y + 8, px + 14, pt.y - 2, iron);
    } else if (std.mem.indexOf(u8, name, "Tether") != null or std.mem.indexOf(u8, name, "Stake") != null or
        std.mem.indexOf(u8, name, "Mooring") != null)
    {
        // Tether or mooring post (P20-02, D-023)
        w.fill_rect(pt.x - 4, pt.y - 14, 8, 28, Color{ .r = 110, .g = 70, .b = 35 });
        w.draw_circle_outline(pt.x, pt.y - 10, 5, Color{ .r = 180, .g = 180, .b = 190 });
    } else if (std.mem.indexOf(u8, name, "Cellar") != null or std.mem.indexOf(u8, name, "Opening") != null) {
        // Cellar hatch or pit opening (P20-02, D-023)
        w.fill_rect(pt.x - 22, pt.y - 14, 44, 28, Color{ .r = 20, .g = 18, .b = 16 });
        w.draw_rect_outline(pt.x - 22, pt.y - 14, 44, 28, Color{ .r = 100, .g = 65, .b = 30 });
        w.fill_rect(pt.x - 8, pt.y - 16, 4, 30, Color{ .r = 140, .g = 90, .b = 45 });
        w.fill_rect(pt.x + 4, pt.y - 16, 4, 30, Color{ .r = 140, .g = 90, .b = 45 });
    } else if (std.mem.indexOf(u8, name, "WreckersChart") != null or std.mem.indexOf(u8, name, "Wreckers Chart") != null) {
        // Wreckers' chart (P20-02, D-023, P35-05)
        w.fill_rect(pt.x - 24, pt.y - 20, 48, 40, Color{ .r = 70, .g = 64, .b = 58 });
        w.draw_rect_outline(pt.x - 24, pt.y - 20, 48, 40, Color{ .r = 130, .g = 120, .b = 110 });
        w.draw_line(pt.x - 18, pt.y - 8, pt.x + 18, pt.y + 2, Color{ .r = 200, .g = 190, .b = 170 });
        w.fill_circle(pt.x - 8, pt.y + 8, 3, Palette.chart_ink);
        w.fill_circle(pt.x + 10, pt.y + 10, 3, Palette.chart_ink);
    } else if (std.mem.indexOf(u8, name, "SeaChest") != null or std.mem.indexOf(u8, name, "Sea Chest") != null) {
        // Sea chest (P20-02, D-023, P35-05)
        w.fill_rect(pt.x - 24, pt.y - 14, 48, 28, Color{ .r = 105, .g = 70, .b = 40 });
        w.draw_rect_outline(pt.x - 24, pt.y - 14, 48, 28, Color{ .r = 70, .g = 45, .b = 25 });
        w.fill_rect(pt.x - 14, pt.y - 14, 4, 28, Color{ .r = 70, .g = 70, .b = 75 });
        w.fill_rect(pt.x + 10, pt.y - 14, 4, 28, Color{ .r = 70, .g = 70, .b = 75 });
    } else if (std.mem.eql(u8, name, "WeathercockProp") or std.mem.eql(u8, name, "Weathercock")) {
        // The copper weathercock, fallen 28 days early: the branch's keystone (P35-07)
        draw_weathercock(w, frame, pt);
    } else if (std.mem.eql(u8, name, "SluiceProp") or std.mem.eql(u8, name, "Sluice")) {
        // The Customs House sluice gate (P35-07)
        w.fill_rect(pt.x - 12, pt.y - 22, 24, 40, Color{ .r = 60, .g = 66, .b = 74 });
        w.draw_rect_outline(pt.x - 12, pt.y - 22, 24, 40, Color{ .r = 140, .g = 150, .b = 160 });
        w.draw_circle_outline(pt.x, pt.y - 6, 9, Color{ .r = 160, .g = 110, .b = 60 });
        if (status_of(frame).weathercock_flooded) {
            w.fill_circle(pt.x, pt.y + 14, 8, Palette.branch_glow);
            w.draw_line(pt.x, pt.y + 10, pt.x - 18, pt.y + 20, Palette.branch_core);
            w.draw_line(pt.x, pt.y + 10, pt.x + 18, pt.y + 20, Palette.branch_core);
        }
    } else if (std.mem.eql(u8, name, "CrankProp") or std.mem.eql(u8, name, "Crank")) {
        // The sluice crank on its hook (P35-07)
        w.draw_line(pt.x - 10, pt.y + 14, pt.x + 8, pt.y - 12, Color{ .r = 120, .g = 124, .b = 130 });
        w.draw_line(pt.x + 8, pt.y - 12, pt.x + 18, pt.y - 12, Color{ .r = 120, .g = 124, .b = 130 });
        w.fill_rect(pt.x + 16, pt.y - 18, 6, 12, Color{ .r = 140, .g = 95, .b = 50 });
        w.draw_circle_outline(pt.x - 10, pt.y + 14, 4, Color.white);
    } else if (std.mem.eql(u8, name, "FogWhirlProp") or std.mem.eql(u8, name, "FogWhirl")) {
        // The fog whirl, the branch's convergence point (P35-07)
        w.fill_circle(pt.x, pt.y, 22, Color{ .r = 100, .g = 106, .b = 118, .a = 190 });
        w.fill_circle(pt.x, pt.y, 14, Palette.branch_glow);
        w.fill_circle(pt.x, pt.y, 6, Palette.branch_core);
        w.draw_circle_outline(pt.x, pt.y, 24, Palette.branch_core);
    } else if (std.mem.eql(u8, name, "NoteProp") or std.mem.eql(u8, name, "Note")) {
        // Hester Quill's post box with the sealed note (P35-07)
        w.fill_rect(pt.x - 3, pt.y - 6, 6, 26, Color{ .r = 70, .g = 56, .b = 44 });
        w.fill_rect(pt.x - 14, pt.y - 22, 28, 16, Color{ .r = 140, .g = 60, .b = 40 });
        w.draw_rect_outline(pt.x - 14, pt.y - 22, 28, 16, Color{ .r = 200, .g = 170, .b = 140 });
        w.fill_rect(pt.x - 8, pt.y - 18, 16, 8, Color{ .r = 236, .g = 228, .b = 210 });
        w.fill_circle(pt.x, pt.y - 14, 2, Color{ .r = 180, .g = 30, .b = 30 });
    } else if (std.mem.eql(u8, name, "Velvet Rope") or std.mem.eql(u8, name, "VelvetRope")) {
        // Long Gallery velvet rope across the far arch
        w.fill_rect(pt.x - 18, pt.y - 14, 5, 32, Color{ .r = 212, .g = 175, .b = 55 });
        w.fill_rect(pt.x + 13, pt.y - 14, 5, 32, Color{ .r = 212, .g = 175, .b = 55 });
        w.fill_circle(pt.x - 16, pt.y - 16, 4, Color{ .r = 245, .g = 198, .b = 80 });
        w.fill_circle(pt.x + 15, pt.y - 16, 4, Color{ .r = 245, .g = 198, .b = 80 });
        w.draw_line(pt.x - 14, pt.y - 10, pt.x, pt.y - 3, Color{ .r = 185, .g = 28, .b = 45 });
        w.draw_line(pt.x, pt.y - 3, pt.x + 14, pt.y - 10, Color{ .r = 185, .g = 28, .b = 45 });
        w.draw_line(pt.x - 14, pt.y - 8, pt.x, pt.y - 1, Color{ .r = 220, .g = 38, .b = 60 });
        w.draw_line(pt.x, pt.y - 1, pt.x + 14, pt.y - 8, Color{ .r = 220, .g = 38, .b = 60 });
    } else if (std.mem.eql(u8, name, "Easel Board") or std.mem.eql(u8, name, "EaselBoard")) {
        // Locked Studio easel with board turned to the wall
        w.draw_line(pt.x, pt.y - 26, pt.x - 14, pt.y + 18, Color{ .r = 130, .g = 90, .b = 54 });
        w.draw_line(pt.x, pt.y - 26, pt.x + 14, pt.y + 18, Color{ .r = 130, .g = 90, .b = 54 });
        w.fill_rect(pt.x - 15, pt.y - 20, 30, 22, Color{ .r = 186, .g = 160, .b = 120 });
        w.draw_rect_outline(pt.x - 15, pt.y - 20, 30, 22, Color{ .r = 90, .g = 62, .b = 36 });
    } else if (std.mem.eql(u8, name, "Bellows")) {
        // Word Foundry: hinged leather bellows
        w.fill_rect(pt.x - 18, pt.y - 10, 24, 20, Color{ .r = 120, .g = 72, .b = 38 });
        w.draw_rect_outline(pt.x - 18, pt.y - 10, 24, 20, Color{ .r = 214, .g = 170, .b = 80 });
        w.fill_rect(pt.x + 6, pt.y - 3, 14, 6, Color{ .r = 180, .g = 140, .b = 55 });
    } else if (std.mem.eql(u8, name, "ColdHearth")) {
        // Word Foundry: cold grate and iron kettle
        w.fill_rect(pt.x - 20, pt.y - 20, 40, 38, Color{ .r = 68, .g = 60, .b = 58 });
        w.draw_rect_outline(pt.x - 20, pt.y - 20, 40, 38, Color{ .r = 110, .g = 100, .b = 96 });
        w.fill_rect(pt.x - 12, pt.y - 6, 24, 22, Color{ .r = 26, .g = 22, .b = 22 });
        w.fill_circle(pt.x - 4, pt.y + 10, 4, Color{ .r = 180, .g = 64, .b = 36 });
        w.fill_circle(pt.x + 4, pt.y + 11, 3, Color{ .r = 150, .g = 48, .b = 28 });
        w.fill_circle(pt.x, pt.y - 1, 7, Color{ .r = 56, .g = 189, .b = 248 });
        w.draw_circle_outline(pt.x, pt.y - 1, 7, Color{ .r = 148, .g = 163, .b = 184 });
    } else if (std.mem.eql(u8, name, "PatternBook")) {
        // Word Foundry: lectern with open folio
        w.fill_rect(pt.x - 3, pt.y, 6, 20, Color{ .r = 100, .g = 68, .b = 38 });
        w.fill_rect(pt.x - 18, pt.y - 16, 36, 18, Color{ .r = 236, .g = 224, .b = 196 });
        w.draw_rect_outline(pt.x - 18, pt.y - 16, 36, 18, Color{ .r = 140, .g = 90, .b = 45 });
        w.draw_line(pt.x, pt.y - 16, pt.x, pt.y + 2, Color{ .r = 140, .g = 90, .b = 45 });
    } else if (std.mem.eql(u8, name, "Crucible")) {
        // Word Foundry: crucible vessel whose glow tracks Kindle / Quench
        const st = status_of(frame);
        if (st.foundry_tempered) {
            w.fill_circle(pt.x, pt.y - 12, 24, Color{ .r = 56, .g = 189, .b = 248, .a = 70 });
        } else if (st.foundry_glowing) {
            w.fill_circle(pt.x, pt.y - 12, 24, Color{ .r = 245, .g = 158, .b = 11, .a = 80 });
        }
        w.fill_rect(pt.x - 18, pt.y - 10, 36, 26, Color{ .r = 72, .g = 76, .b = 84 });
        w.draw_rect_outline(pt.x - 18, pt.y - 10, 36, 26, Color{ .r = 148, .g = 163, .b = 184 });
        const bowl = if (st.foundry_tempered)
            Color{ .r = 125, .g = 211, .b = 252 }
        else if (st.foundry_glowing)
            Color{ .r = 251, .g = 191, .b = 36 }
        else
            Color{ .r = 38, .g = 40, .b = 46 };
        w.fill_rect(pt.x - 14, pt.y - 14, 28, 8, bowl);
    } else if (std.mem.eql(u8, name, "TallyBoard")) {
        // Cinder Table: slate chalkboard tally stand
        w.draw_line(pt.x - 12, pt.y + 18, pt.x - 8, pt.y - 16, Color{ .r = 120, .g = 80, .b = 45 });
        w.draw_line(pt.x + 12, pt.y + 18, pt.x + 8, pt.y - 16, Color{ .r = 120, .g = 80, .b = 45 });
        w.fill_rect(pt.x - 16, pt.y - 18, 32, 24, Color{ .r = 30, .g = 36, .b = 44 });
        w.draw_rect_outline(pt.x - 16, pt.y - 18, 32, 24, Color{ .r = 160, .g = 115, .b = 65 });
        w.draw_line(pt.x - 10, pt.y - 10, pt.x + 10, pt.y - 10, Color{ .r = 226, .g = 232, .b = 240 });
        w.draw_line(pt.x - 10, pt.y - 3, pt.x + 6, pt.y - 3, Color{ .r = 245, .g = 158, .b = 11 });
    } else if (std.mem.eql(u8, name, "Tokens")) {
        // Cinder Table: wooden tray of brass scoring counters
        w.fill_rect(pt.x - 16, pt.y - 6, 32, 14, Color{ .r = 110, .g = 70, .b = 35 });
        w.draw_rect_outline(pt.x - 16, pt.y - 6, 32, 14, Color{ .r = 175, .g = 130, .b = 75 });
        w.fill_circle(pt.x - 6, pt.y - 1, 5, Color{ .r = 234, .g = 179, .b = 8 });
        w.fill_circle(pt.x + 5, pt.y - 2, 5, Color{ .r = 250, .g = 204, .b = 21 });
    } else if (sc.is_bell_base_scene or sc.is_bell_belfry_scene) {
        // The Bell Tower draws its props in its backdrop (D-030).
    } else {
        return false;
    }
    return true;
}

/// The copper weathercock (P35-07): drawn as the attic prop, and at the fog whirl once Wren
/// carries it there.
fn draw_weathercock(w: *Canvas, frame: *const RenderFrame, pt: anytype) void {
    const copper = Color{ .r = 184, .g = 115, .b = 51 };
    const verdigris = Color{ .r = 72, .g = 160, .b = 130 };
    w.draw_line(pt.x, pt.y + 18, pt.x, pt.y - 6, Color{ .r = 90, .g = 80, .b = 70 });
    w.draw_line(pt.x - 16, pt.y + 12, pt.x + 16, pt.y + 12, Color{ .r = 90, .g = 80, .b = 70 });
    w.fill_circle(pt.x - 2, pt.y - 10, 10, copper);
    w.fill_circle(pt.x + 10, pt.y - 18, 5, copper);
    w.fill_rect(pt.x - 20, pt.y - 20, 8, 14, verdigris);
    w.draw_line(pt.x + 14, pt.y - 18, pt.x + 20, pt.y - 16, Color{ .r = 250, .g = 204, .b = 21 });
    w.draw_circle_outline(pt.x - 2, pt.y - 10, 10, Color{ .r = 230, .g = 170, .b = 110 });
    if (status_of(frame).branch_active) {
        w.draw_circle_outline(pt.x, pt.y - 6, 26, Palette.branch_glow);
    }
}

fn actor(w: *Canvas, frame: *const RenderFrame, view: r.ActorView) bool {
    const e = view.entity;
    const name = e.get_name();
    const layout = view.layout;
    const pt = layout.pos;
    const layout_resolver = view.labels;
    if (std.mem.eql(u8, name, "Cat")) {
        // Cat (Player): Orange token with cat ears
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.cat_color);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        // Ears
        w.fill_rect(pt.x - 12, pt.y - ACTOR_SCREEN_RADIUS - 4, 6, 6, Palette.cat_color);
        w.fill_rect(pt.x + 6, pt.y - ACTOR_SCREEN_RADIUS - 4, 6, 6, Palette.cat_color);

        // Label
        layout_resolver.submit(TextLabel.init(
            "Cat (Player)",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Palette.cat_color),
            .actor_name,
            .actor_name,
        ));

        // Carried Cheese
        if (status_of(frame).cheese_holder == e.entity) {
            w.fill_circle(pt.x + 14, pt.y - 10, 8, Palette.cheese_color);
            w.draw_circle_outline(pt.x + 14, pt.y - 10, 8, Color.white);
            w.draw_text("Cheese", pt.x + 24, pt.y - 14, 1, Palette.cheese_color);
        }
    } else if (std.mem.eql(u8, name, "Guard")) {
        // Guard: Steel Blue token
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.guard_color);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        // Shield visor
        w.fill_rect(pt.x - 8, pt.y - 4, 16, 6, Color.white);

        // Label
        layout_resolver.submit(TextLabel.init(
            "Guard",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Palette.guard_color),
            .actor_name,
            .actor_name,
        ));

        // Carried Cheese
        if (status_of(frame).cheese_holder == e.entity) {
            w.fill_circle(pt.x + 14, pt.y - 10, 8, Palette.cheese_color);
            w.draw_circle_outline(pt.x + 14, pt.y - 10, 8, Color.white);
            w.draw_text("Cheese", pt.x + 24, pt.y - 14, 1, Palette.cheese_color);
        }

        // Charmed status
        if (status_of(frame).charmed_target == e.entity) {
            layout_resolver.submit(TextLabel.init(
                "[Charmed!]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.cue_alert),
                .actor_status,
                .actor_alert,
            ));
        }
    } else if (std.mem.eql(u8, name, "Bard")) {
        // Bard: Purple token
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.bard_color);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        // Feather cap / lute indicator
        w.fill_rect(pt.x - 2, pt.y - ACTOR_SCREEN_RADIUS - 6, 4, 8, Color.white);

        // Label
        layout_resolver.submit(TextLabel.init(
            "Bard",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Palette.bard_color),
            .actor_name,
            .actor_name,
        ));
    } else if (std.mem.eql(u8, name, "Tamsin") and detect(frame).is_spitting_scene) {
        // Tamsin at the fair (P35-03): her Brackwater Barbs colours, with the spit status
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.tamsin_coat);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        // Dark hair
        w.fill_circle(pt.x, pt.y - 8, 8, Palette.tamsin_hair);

        // Label
        layout_resolver.submit(TextLabel.init(
            "Tamsin",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Palette.judge_feather),
            .actor_name,
            .actor_name,
        ));

        // Spit Status
        const spit_str = if (status_of(frame).spit_is_thick) "[Thick Spit Ready!]" else "[Spit: Thin]";
        const spit_col = if (status_of(frame).spit_is_thick) Palette.spit_color else Color.hud_subtext;
        const spit_prio: LabelPriority = if (status_of(frame).spit_is_thick) .actor_alert else .actor_status;
        layout_resolver.submit(TextLabel.init(
            spit_str,
            pt.x,
            pt.y,
            .below,
            ACTOR_SCREEN_RADIUS + 4,
            1,
            to_layout(spit_col),
            .actor_status,
            spit_prio,
        ));
    } else if (std.mem.eql(u8, name, "JudgeMarrow")) {
        // Judge Marrow: Velvet red coat, fancy hat
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.organiser_coat);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        // Cocked hat / feather
        w.fill_rect(pt.x - 8, pt.y - ACTOR_SCREEN_RADIUS - 4, 16, 5, Color.black);
        w.fill_rect(pt.x - 2, pt.y - ACTOR_SCREEN_RADIUS - 8, 4, 6, Palette.judge_feather);

        // Label
        layout_resolver.submit(TextLabel.init(
            "Judge Marrow",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Palette.organiser_coat),
            .actor_name,
            .actor_name,
        ));

        // Distracted / watching status
        const org_str = if (status_of(frame).judge_distracted) "[DISTRACTED!]" else "[Watching]";
        const org_col = if (status_of(frame).judge_distracted) Color.cue_alert else Color.status_running;
        const org_prio: LabelPriority = if (status_of(frame).judge_distracted) .actor_alert else .actor_status;
        layout_resolver.submit(TextLabel.init(
            org_str,
            pt.x,
            pt.y,
            .below,
            ACTOR_SCREEN_RADIUS + 4,
            1,
            to_layout(org_col),
            .actor_status,
            org_prio,
        ));
    } else if (std.mem.eql(u8, name, "Fairgoers")) {
        // Fairgoers: Crowd of spectator circles
        w.fill_circle(pt.x - 8, pt.y, ACTOR_SCREEN_RADIUS - 2, Palette.onlookers_color);
        w.fill_circle(pt.x + 8, pt.y, ACTOR_SCREEN_RADIUS - 2, Palette.onlookers_color);
        w.fill_circle(pt.x, pt.y - 6, ACTOR_SCREEN_RADIUS - 2, Color{ .r = 140, .g = 100, .b = 160 });
        w.draw_circle_outline(pt.x, pt.y - 6, ACTOR_SCREEN_RADIUS - 2, Color.white);

        // Label
        layout_resolver.submit(TextLabel.init(
            "Fairgoers",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Palette.onlookers_color),
            .actor_name,
            .actor_name,
        ));
        if (status_of(frame).judge_distracted) {
            layout_resolver.submit(TextLabel.init(
                "[Looking Offstage]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.cue_alert),
                .actor_status,
                .actor_alert,
            ));
        }
    } else if (std.mem.eql(u8, name, "Tamsin") and (detect(frame).is_lamp_point_scene or detect(frame).is_wreckers_cellar_scene)) {
        // Tamsin on Lamp Point (P20-02, D-023, P35-05): her Brackwater Barbs colours, with
        // stars while Cudgel has her down
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.tamsin_coat);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_circle(pt.x, pt.y - 8, 8, Palette.tamsin_hair);

        // Dizzy stars if knocked down
        if (status_of(frame).tamsin_knocked_down) {
            w.fill_circle(pt.x - 12, pt.y - 16, 3, Color{ .r = 250, .g = 204, .b = 21 });
            w.fill_circle(pt.x, pt.y - 20, 4, Color{ .r = 254, .g = 240, .b = 138 });
            w.fill_circle(pt.x + 12, pt.y - 16, 3, Color{ .r = 250, .g = 204, .b = 21 });
        }

        // Label
        layout_resolver.submit(TextLabel.init(
            "Tamsin",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 250, .g = 204, .b = 21 }),
            .actor_name,
            .actor_name,
        ));

        // Status
        if (status_of(frame).tamsin_knocked_down) {
            layout_resolver.submit(TextLabel.init(
                "[KNOCKED DOWN!]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.cue_alert),
                .actor_status,
                .actor_alert,
            ));
        } else {
            layout_resolver.submit(TextLabel.init(
                "[Standing]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.hud_subtext),
                .actor_status,
                .actor_status,
            ));
        }
    } else if (std.mem.eql(u8, name, "Cudgel")) {
        // Cudgel, the lighthouse keeper's donkey (P20-02, D-023, P35-05): grey-brown coat,
        // long dark-tipped ears, pale muzzle, red rope halter
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.donkey_coat);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        // Long ears
        w.fill_rect(pt.x - 9, pt.y - 24, 5, 16, Palette.donkey_coat);
        w.fill_rect(pt.x + 4, pt.y - 24, 5, 16, Palette.donkey_coat);
        w.fill_rect(pt.x - 9, pt.y - 24, 5, 5, Palette.donkey_ears);
        w.fill_rect(pt.x + 4, pt.y - 24, 5, 5, Palette.donkey_ears);

        // Pale muzzle and the halter's ring
        w.fill_circle(pt.x, pt.y + 6, 6, Color{ .r = 215, .g = 208, .b = 195 });
        w.fill_rect(pt.x - 8, pt.y - 2, 16, 3, Palette.donkey_halter);
        w.fill_circle(pt.x, pt.y + 2, 3, Color{ .r = 180, .g = 180, .b = 190 });

        // Tangled coils if tangled
        if (status_of(frame).donkey_tangled) {
            w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS + 3, Palette.rope_color);
            w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS + 6, Palette.rope_color);
            w.fill_circle(pt.x - 10, pt.y - 18, 3, Color{ .r = 250, .g = 204, .b = 21 });
            w.fill_circle(pt.x + 10, pt.y - 18, 3, Color{ .r = 250, .g = 204, .b = 21 });
        }

        // Label
        layout_resolver.submit(TextLabel.init(
            "Cudgel",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color.hud_text),
            .actor_name,
            .actor_name,
        ));

        // Status
        if (status_of(frame).donkey_tangled) {
            layout_resolver.submit(TextLabel.init(
                "[TANGLED IN ROPE!]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.status_running),
                .actor_status,
                .actor_alert,
            ));
        } else if (status_of(frame).donkey_retreating) {
            layout_resolver.submit(TextLabel.init(
                "[AMBLING BACK TO HIS POST]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.status_paused),
                .actor_status,
                .actor_alert,
            ));
        } else if (status_of(frame).donkey_charging) {
            layout_resolver.submit(TextLabel.init(
                "[CHARGING!]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.cue_alert),
                .actor_status,
                .actor_alert,
            ));
        } else {
            layout_resolver.submit(TextLabel.init(
                "[Guarding the Hatch]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.cue_alert),
                .actor_status,
                .actor_status,
            ));
        }
    } else if (std.mem.eql(u8, name, "Ossie")) {
        // Ossie, deckhand of 1712 (P21-03, D-025, P35-06): striped jersey, knitted cap
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.ossie_jersey);
        w.fill_rect(pt.x - 12, pt.y - 2, 24, 3, Palette.gull_white);
        w.fill_rect(pt.x - 12, pt.y + 6, 24, 3, Palette.gull_white);
        w.fill_circle(pt.x, pt.y - 12, 9, Color{ .r = 230, .g = 175, .b = 135 });
        w.fill_rect(pt.x - 10, pt.y - 22, 20, 7, Palette.ossie_cap);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        layout_resolver.submit(TextLabel.init("Ossie", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color.hud_text), .actor_name, .actor_name));
    } else if (std.mem.eql(u8, name, "Nell")) {
        // Nell of Brine's Boarding House, 1912 (P21-03, D-025, P35-06): green shirtwaist,
        // spectacles, hair in a bun
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.nell_shirt);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_circle(pt.x, pt.y - 10, 9, Color{ .r = 240, .g = 200, .b = 170 });
        w.fill_circle(pt.x, pt.y - 20, 5, Color{ .r = 110, .g = 70, .b = 40 });
        w.draw_circle_outline(pt.x - 4, pt.y - 10, 3, Color.black);
        w.draw_circle_outline(pt.x + 4, pt.y - 10, 3, Color.black);

        layout_resolver.submit(TextLabel.init("Nell", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 2, 2, to_layout(Color.hud_text), .actor_name, .actor_name));
    } else if (std.mem.eql(u8, name, "Juno")) {
        // Juno, navigator of 2112 (P21-03, D-025, P35-06): oilskin coat, red hair; white and
        // blue once Widow Fenn's banner is her disguise
        const coat = if (status_of(frame).tides_juno_disguised) Palette.gull_white else Palette.juno_coat;
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, coat);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_circle(pt.x, pt.y - 12, 9, Color{ .r = 235, .g = 190, .b = 160 });
        w.fill_rect(pt.x - 11, pt.y - 20, 22, 6, Palette.juno_hair);
        if (status_of(frame).tides_juno_disguised) {
            draw_gull_mark(w, pt.x, pt.y + 6);
        }

        layout_resolver.submit(TextLabel.init("Juno", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color.hud_text), .actor_name, .actor_name));
        if (status_of(frame).tides_juno_disguised) {
            layout_resolver.submit(TextLabel.init("[DISGUISED AS A GULL]", pt.x, pt.y, .below, ACTOR_SCREEN_RADIUS + 4, 1, to_layout(Palette.flock_blue), .actor_status, .actor_status));
        }
    } else if (std.mem.eql(u8, name, "FounderGale")) {
        // Founder Harrow Gale (P21-03, D-025, P35-06): tarred coat, grey beard, felling axe
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.gale_coat);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_circle(pt.x, pt.y - 12, 9, Color{ .r = 220, .g = 170, .b = 130 });
        w.fill_rect(pt.x - 7, pt.y - 8, 14, 8, Color{ .r = 170, .g = 170, .b = 175 });
        w.fill_rect(pt.x - 10, pt.y - 23, 20, 5, Color{ .r = 40, .g = 35, .b = 30 });
        w.draw_line(pt.x + 12, pt.y + 4, pt.x + 20, pt.y - 10, Color{ .r = 130, .g = 85, .b = 45 });
        w.fill_rect(pt.x + 16, pt.y - 14, 8, 6, Color{ .r = 180, .g = 185, .b = 195 });

        layout_resolver.submit(TextLabel.init("Founder Gale", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color.hud_text), .actor_name, .actor_name));
    } else if (std.mem.eql(u8, name, "WidowFenn")) {
        // Widow Fenn (P21-03, D-025, P35-06): black weeds, white cap, needle and thread
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.fenn_dress);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_circle(pt.x, pt.y - 12, 9, Color{ .r = 235, .g = 200, .b = 175 });
        w.fill_rect(pt.x - 10, pt.y - 22, 20, 6, Color.white);
        w.draw_line(pt.x + 10, pt.y + 6, pt.x + 18, pt.y - 2, Color{ .r = 200, .g = 205, .b = 215 });
        w.draw_line(pt.x + 18, pt.y - 2, pt.x + 20, pt.y + 8, Color{ .r = 220, .g = 38, .b = 38 });

        layout_resolver.submit(TextLabel.init("Widow Fenn", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color.hud_text), .actor_name, .actor_name));
    } else if (std.mem.eql(u8, name, "AdmiralSquall")) {
        // Admiral Squall (P21-03, D-025, P35-06): a gull the size of a rowing boat, in a
        // gold-braided bicorne
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS + 4, Palette.gull_white);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS + 4, Color{ .r = 148, .g = 163, .b = 184 });
        w.fill_rect(pt.x - ACTOR_SCREEN_RADIUS - 6, pt.y - 2, 10, 14, Color{ .r = 148, .g = 163, .b = 184 });
        w.fill_rect(pt.x + ACTOR_SCREEN_RADIUS - 4, pt.y - 2, 10, 14, Color{ .r = 148, .g = 163, .b = 184 });
        w.fill_rect(pt.x + 6, pt.y - 6, 14, 5, Color{ .r = 250, .g = 204, .b = 21 });
        w.fill_circle(pt.x + 2, pt.y - 9, 2, Color.black);
        w.fill_rect(pt.x - 12, pt.y - ACTOR_SCREEN_RADIUS - 8, 24, 6, Color{ .r = 30, .g = 41, .b = 59 });
        w.fill_rect(pt.x - 12, pt.y - ACTOR_SCREEN_RADIUS - 3, 24, 2, Color{ .r = 250, .g = 204, .b = 21 });

        layout_resolver.submit(TextLabel.init("Admiral Squall", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 6, 2, to_layout(Color.hud_text), .actor_name, .actor_name));
    } else if (std.mem.eql(u8, name, "WeathercockProp")) {
        // The keystone is a moving entity so loop closure can check where it stands. In the
        // attic its prop art shows it; on the hill it is drawn where it was put, in the whirl.
        if (detect(frame).is_weathercock_hill_scene) draw_weathercock(w, frame, pt);
    } else if (std.mem.eql(u8, name, "Wren") and (detect(frame).is_weathercock_attic_scene or detect(frame).is_weathercock_customs_scene or detect(frame).is_weathercock_hill_scene)) {
        // Wren Halloway (the grid proof has its own Wren; this art is scoped to these scenes): apprentice clerk in a grey coat, ink-stained cuffs (P35-07)
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 88, .g = 92, .b = 104 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        // Brown hair pinned up
        w.fill_circle(pt.x, pt.y - 10, 9, Color{ .r = 96, .g = 60, .b = 34 });
        w.fill_circle(pt.x + 8, pt.y - 16, 4, Color{ .r = 96, .g = 60, .b = 34 });
        // The current she follows, at her chest while the branch lives
        w.fill_circle(pt.x, pt.y + 2, 4, Palette.branch_core);
        w.draw_circle_outline(pt.x, pt.y + 2, 6, Palette.branch_glow);

        layout_resolver.submit(TextLabel.init("Wren", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color.hud_text), .actor_name, .actor_name));
        if (status_of(frame).branch_active) {
            layout_resolver.submit(TextLabel.init("[RECEIVER]", pt.x, pt.y, .below, ACTOR_SCREEN_RADIUS + 4, 1, to_layout(Palette.branch_glow), .actor_status, .actor_status));
        }
    } else if (std.mem.eql(u8, name, "PilotAshe")) {
        // Pilot Ashe's echo: wet oilskins, sou'wester, weed in his beard (P35-07)
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS + 2, Palette.ashe_oilskin);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS + 2, Color{ .r = 200, .g = 230, .b = 236 });
        // Sou'wester brim
        w.fill_rect(pt.x - 16, pt.y - ACTOR_SCREEN_RADIUS - 2, 32, 5, Palette.ashe_oilskin);
        w.fill_circle(pt.x, pt.y - ACTOR_SCREEN_RADIUS - 4, 8, Palette.ashe_oilskin);
        // Pale eyes and a weedy beard
        w.fill_circle(pt.x - 5, pt.y - 4, 2, Color{ .r = 200, .g = 230, .b = 236 });
        w.fill_circle(pt.x + 5, pt.y - 4, 2, Color{ .r = 200, .g = 230, .b = 236 });
        w.fill_rect(pt.x - 8, pt.y + 4, 16, 8, Color{ .r = 60, .g = 96, .b = 60 });
        // Dripping water
        w.draw_line(pt.x - 10, pt.y + 14, pt.x - 10, pt.y + 20, Palette.branch_glow);
        w.draw_line(pt.x + 10, pt.y + 14, pt.x + 10, pt.y + 22, Palette.branch_glow);

        layout_resolver.submit(TextLabel.init("Pilot Ashe", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color.hud_text), .actor_name, .actor_name));
        layout_resolver.submit(TextLabel.init("[ECHO]", pt.x, pt.y, .below, ACTOR_SCREEN_RADIUS + 4, 1, to_layout(Palette.branch_glow), .actor_status, .actor_status));
    } else if (std.mem.eql(u8, name, "Pell") and (detect(frame).is_weathercock_attic_scene or detect(frame).is_weathercock_customs_scene or detect(frame).is_weathercock_hill_scene)) {
        // Pell, junior tide-waiter: blue Customs coat, quill behind the ear (P35-07)
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 36, .g = 60, .b = 120 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_circle(pt.x, pt.y - 10, 8, Color{ .r = 200, .g = 150, .b = 70 });
        w.draw_line(pt.x + 8, pt.y - 14, pt.x + 16, pt.y - 24, Color{ .r = 236, .g = 228, .b = 210 });
        w.fill_rect(pt.x - 6, pt.y + 2, 12, 3, Color{ .r = 214, .g = 170, .b = 80 });

        layout_resolver.submit(TextLabel.init("Pell", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color.hud_text), .actor_name, .actor_name));
    } else if (std.mem.eql(u8, name, "HesterQuill")) {
        // Hester Quill, keeper of the storm almanac: shawl, white hair, the almanac (P35-07)
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 96, .g = 70, .b = 96 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_circle(pt.x, pt.y - 12, 10, Color{ .r = 232, .g = 232, .b = 236 });
        w.fill_rect(pt.x - 14, pt.y + 2, 28, 6, Color{ .r = 70, .g = 96, .b = 80 });
        // The almanac under her arm
        w.fill_rect(pt.x + 8, pt.y + 4, 11, 9, Color{ .r = 110, .g = 40, .b = 30 });
        w.draw_rect_outline(pt.x + 8, pt.y + 4, 11, 9, Color{ .r = 214, .g = 170, .b = 80 });

        layout_resolver.submit(TextLabel.init("Hester Quill", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color.hud_text), .actor_name, .actor_name));
        layout_resolver.submit(TextLabel.init("[ALMANAC KEEPER]", pt.x, pt.y, .below, ACTOR_SCREEN_RADIUS + 4, 1, to_layout(Color.hud_subtext), .actor_status, .actor_status));
    } else if (std.mem.eql(u8, name, "Tamsin") and (detect(frame).is_inn_scene or detect(frame).is_yard_scene or detect(frame).is_office_scene)) {
        // Tamsin on the trail of a berth (P35-04): her Brackwater Barbs colours, and the
        // borrowed grey beard once she wears it
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.tamsin_coat);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_circle(pt.x, pt.y - 8, 8, Palette.tamsin_hair);
        if (status_of(frame).tamsin_disguised) {
            w.fill_rect(pt.x - 7, pt.y + 2, 14, 7, Palette.beard_grey);
            w.draw_rect_outline(pt.x - 7, pt.y + 2, 14, 7, Color{ .r = 250, .g = 204, .b = 21 });
        }

        // Label
        layout_resolver.submit(TextLabel.init(
            "Tamsin",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 250, .g = 204, .b = 21 }),
            .actor_name,
            .actor_name,
        ));

        // Status
        if (status_of(frame).tamsin_disguised) {
            layout_resolver.submit(TextLabel.init(
                "[DISGUISED AS ROOK!]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.status_running),
                .actor_status,
                .actor_alert,
            ));
        } else {
            layout_resolver.submit(TextLabel.init(
                "[Undisguised]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.hud_subtext),
                .actor_status,
                .actor_status,
            ));
        }
    } else if (std.mem.eql(u8, name, "CaptainRook")) {
        // Captain Ansel Rook: navy coat, a real grey beard (P14-02, D-016, P35-04)
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.rook_coat);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        // Grey hair and beard
        w.fill_circle(pt.x, pt.y - 8, 8, Palette.beard_grey);
        w.fill_rect(pt.x - 7, pt.y + 2, 14, 7, Palette.beard_grey);

        // Label
        layout_resolver.submit(TextLabel.init(
            "Captain Rook",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 147, .g = 197, .b = 253 }),
            .actor_name,
            .actor_name,
        ));
        layout_resolver.submit(TextLabel.init(
            "[Captain]",
            pt.x,
            pt.y,
            .below,
            ACTOR_SCREEN_RADIUS + 4,
            1,
            to_layout(Color.hud_subtext),
            .actor_status,
            .actor_status,
        ));
    } else if (std.mem.eql(u8, name, "PurserWick")) {
        // Purser Wick: crimson waistcoat, auburn hair (P14-02, D-016, P35-04)
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.purser_vest);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        // Auburn hair
        w.fill_circle(pt.x, pt.y - 8, 8, Palette.purser_hair);

        // Label
        layout_resolver.submit(TextLabel.init(
            "Purser Wick",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 252, .g = 165, .b = 165 }),
            .actor_name,
            .actor_name,
        ));
        layout_resolver.submit(TextLabel.init(
            "[Berth Counter]",
            pt.x,
            pt.y,
            .below,
            ACTOR_SCREEN_RADIUS + 4,
            1,
            to_layout(Color.hud_subtext),
            .actor_status,
            .actor_status,
        ));
    } else if (std.mem.eql(u8, name, "Bramble")) {
        // Bramble: a shaggy grey dog with floppy ears (P14-02, D-016, P35-04). Dark fur with a
        // dark rim and no white ring, so he never reads as a mark's grey circle.
        // Tail, drawn first so the body overlaps it
        w.fill_rect(pt.x + ACTOR_SCREEN_RADIUS - 6, pt.y - 14, 5, 12, Palette.bramble_coat);
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS - 2, Palette.bramble_coat);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS - 2, Palette.bramble_nose);

        // Floppy ears
        w.fill_rect(pt.x - ACTOR_SCREEN_RADIUS, pt.y - 8, 6, 12, Palette.bramble_ear);
        w.fill_rect(pt.x + ACTOR_SCREEN_RADIUS - 6, pt.y - 8, 6, 12, Palette.bramble_ear);

        // Pale muzzle, eyes, and nose
        w.fill_circle(pt.x, pt.y + 4, 7, Palette.bramble_muzzle);
        w.fill_rect(pt.x - 6, pt.y - 6, 3, 3, Color.black);
        w.fill_rect(pt.x + 3, pt.y - 6, 3, 3, Color.black);
        w.fill_rect(pt.x - 2, pt.y + 1, 5, 4, Palette.bramble_nose);

        // Label
        layout_resolver.submit(TextLabel.init(
            "Bramble",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color.hud_text),
            .actor_name,
            .actor_name,
        ));

        if (status_of(frame).dog_startled) {
            layout_resolver.submit(TextLabel.init(
                "[STARTLED!]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.cue_alert),
                .actor_status,
                .actor_alert,
            ));
        } else {
            layout_resolver.submit(TextLabel.init(
                "[Napping]",
                pt.x,
                pt.y,
                .below,
                ACTOR_SCREEN_RADIUS + 4,
                1,
                to_layout(Color.hud_subtext),
                .actor_status,
                .actor_status,
            ));
        }
    } else if (std.mem.eql(u8, name, "DoryQuill")) {
        // Dory Quill: sea-green smock, knotted headscarf, and a boathook over her shoulder
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 13, .g = 148, .b = 136 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_rect(pt.x - 9, pt.y - ACTOR_SCREEN_RADIUS - 2, 18, 5, Color{ .r = 250, .g = 204, .b = 21 });
        w.draw_line(pt.x + 8, pt.y + 10, pt.x + 16, pt.y - 18, Color{ .r = 180, .g = 140, .b = 90 });
        w.draw_line(pt.x + 16, pt.y - 18, pt.x + 20, pt.y - 14, Color{ .r = 203, .g = 213, .b = 225 });
        layout_resolver.submit(TextLabel.init(
            r.words(name),
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 153, .g = 246, .b = 228 }),
            .actor_name,
            .actor_name,
        ));
        layout_resolver.submit(TextLabel.init(
            "[Fencer]",
            pt.x,
            pt.y,
            .below,
            ACTOR_SCREEN_RADIUS + 4,
            1,
            to_layout(Color.hud_subtext),
            .actor_status,
            .actor_status,
        ));
    } else if (std.mem.eql(u8, name, "BosunPike") or std.mem.eql(u8, name, "OldGannet")) {
        // Bosun Pike / Old Gannet: crimson vest, tricorn hat, eye patch
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 185, .g = 28, .b = 28 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        // Tricorn hat
        w.fill_rect(pt.x - 10, pt.y - ACTOR_SCREEN_RADIUS - 4, 20, 6, Color.black);
        // Eye patch
        w.fill_rect(pt.x + 1, pt.y - 4, 6, 6, Color.black);
        w.draw_line(pt.x - 6, pt.y - 7, pt.x + 8, pt.y - 1, Color.black);

        // Label
        layout_resolver.submit(TextLabel.init(
            r.words(name),
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 252, .g = 165, .b = 165 }),
            .actor_name,
            .actor_name,
        ));
        layout_resolver.submit(TextLabel.init(
            "[Fencer]",
            pt.x,
            pt.y,
            .below,
            ACTOR_SCREEN_RADIUS + 4,
            1,
            to_layout(Color.hud_subtext),
            .actor_status,
            .actor_status,
        ));
    } else if (std.mem.eql(u8, name, "Tamsin")) {
        // Tamsin (player): sea-green coat, dark hair
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.tamsin_coat);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_circle(pt.x, pt.y - 8, 8, Palette.tamsin_hair);

        layout_resolver.submit(TextLabel.init(
            "Tamsin",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 153, .g = 246, .b = 228 }),
            .actor_name,
            .actor_name,
        ));
    } else if (std.mem.eql(u8, name, "Vell")) {
        // Mistress Vell: the fencing mistress of Brackwater. Crimson sash, fencing stance
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 225, .g = 29, .b = 72 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 250, .g = 204, .b = 21 });

        // Crimson headband
        w.fill_rect(pt.x - 8, pt.y - 10, 16, 5, Color{ .r = 244, .g = 63, .b = 94 });

        // Label
        layout_resolver.submit(TextLabel.init(
            "Vell",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 254, .g = 205, .b = 211 }),
            .actor_name,
            .actor_name,
        ));
        layout_resolver.submit(TextLabel.init(
            "[Fencing Mistress]",
            pt.x,
            pt.y,
            .below,
            ACTOR_SCREEN_RADIUS + 4,
            1,
            to_layout(Color{ .r = 250, .g = 204, .b = 21 }),
            .actor_status,
            .actor_status,
        ));
    } else if (std.mem.eql(u8, name, "Barkeep")) {
        // Barkeep: Brown vest, white apron
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 120, .g = 70, .b = 40 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        // Apron
        w.fill_rect(pt.x - 6, pt.y - 2, 12, 10, Color.white);

        // Label
        layout_resolver.submit(TextLabel.init(
            "Barkeep",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 253, .g = 230, .b = 138 }),
            .actor_name,
            .actor_name,
        ));
        layout_resolver.submit(TextLabel.init(
            "[Drowned Lantern]",
            pt.x,
            pt.y,
            .below,
            ACTOR_SCREEN_RADIUS + 4,
            1,
            to_layout(Color.hud_subtext),
            .actor_status,
            .actor_status,
        ));
    } else if (std.mem.eql(u8, name, "Citizen")) {
        // Citizen of Brackwater: green coat
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 16, .g = 120, .b = 70 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        // Label
        layout_resolver.submit(TextLabel.init(
            "Citizen",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 167, .g = 243, .b = 208 }),
            .actor_name,
            .actor_name,
        ));
        layout_resolver.submit(TextLabel.init(
            "[Citizen]",
            pt.x,
            pt.y,
            .below,
            ACTOR_SCREEN_RADIUS + 4,
            1,
            to_layout(Color.hud_subtext),
            .actor_status,
            .actor_status,
        ));
    } else if (std.mem.eql(u8, name, "Sheriff")) {
        // Sheriff: Navy lawman coat & gold star badge (P18-03, D-021)
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 30, .g = 58, .b = 138 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_rect(pt.x - 10, pt.y - ACTOR_SCREEN_RADIUS - 4, 20, 5, Color{ .r = 120, .g = 75, .b = 35 });
        w.fill_circle(pt.x + 5, pt.y + 2, 4, Color{ .r = 250, .g = 204, .b = 21 });

        layout_resolver.submit(TextLabel.init(
            "Sheriff",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 147, .g = 197, .b = 253 }),
            .actor_name,
            .actor_name,
        ));
        const st = if (status_of(frame).village_warrant_active) "[Warrant Hunt!]" else "[Lawman]";
        const st_col = if (status_of(frame).village_warrant_active) Color.cue_alert else Color.hud_subtext;
        const st_prio: LabelPriority = if (status_of(frame).village_warrant_active) .actor_alert else .actor_status;
        layout_resolver.submit(TextLabel.init(
            st,
            pt.x,
            pt.y,
            .below,
            ACTOR_SCREEN_RADIUS + 4,
            1,
            to_layout(st_col),
            .actor_status,
            st_prio,
        ));
    } else if (std.mem.eql(u8, name, "Baker")) {
        // Baker: White tunic & chef toque hat (P18-03, D-021)
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 217, .g = 119, .b = 6 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_rect(pt.x - 7, pt.y - ACTOR_SCREEN_RADIUS - 8, 14, 9, Color.white);

        layout_resolver.submit(TextLabel.init(
            "Baker",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 254, .g = 240, .b = 138 }),
            .actor_name,
            .actor_name,
        ));
    } else if (std.mem.eql(u8, name, "Farmer")) {
        // Farmer: Earthy green tunic & golden straw hat (P18-03, D-021)
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 22, .g = 101, .b = 52 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_rect(pt.x - 11, pt.y - ACTOR_SCREEN_RADIUS - 4, 22, 5, Color{ .r = 250, .g = 204, .b = 21 });

        layout_resolver.submit(TextLabel.init(
            "Farmer",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 134, .g = 239, .b = 172 }),
            .actor_name,
            .actor_name,
        ));
    } else if (std.mem.eql(u8, name, "Innkeeper")) {
        // Innkeeper: Warm burgundy coat & apron (P18-03, D-021)
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 153, .g = 27, .b = 27 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_rect(pt.x - 6, pt.y - 2, 12, 10, Color.white);

        layout_resolver.submit(TextLabel.init(
            "Innkeeper",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 252, .g = 165, .b = 165 }),
            .actor_name,
            .actor_name,
        ));
    } else if (std.mem.eql(u8, name, "Gossip")) {
        // Gossip: Royal purple cloak & plume (P18-03, D-021)
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Palette.bard_color);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_rect(pt.x - 2, pt.y - ACTOR_SCREEN_RADIUS - 7, 4, 8, Color{ .r = 250, .g = 204, .b = 21 });

        layout_resolver.submit(TextLabel.init(
            "Gossip",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color{ .r = 216, .g = 180, .b = 254 }),
            .actor_name,
            .actor_name,
        ));
    } else if (std.mem.eql(u8, name, "Drifter")) {
        // Drifter: Weathered cloak, shows crime/arrest state (P18-03, D-021)
        const d_col = if (status_of(frame).village_arrest_made)
            Color{ .r = 100, .g = 116, .b = 139 }
        else if (status_of(frame).village_crime_active)
            Color.cue_alert
        else
            Color{ .r = 101, .g = 163, .b = 13 };
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, d_col);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

        layout_resolver.submit(TextLabel.init(
            "Drifter",
            pt.x,
            pt.y,
            .above,
            ACTOR_SCREEN_RADIUS + 2,
            2,
            to_layout(Color.white),
            .actor_name,
            .actor_name,
        ));
        const st = if (status_of(frame).village_arrest_made)
            "[ARRESTED]"
        else if (status_of(frame).village_crime_active)
            "[THIEF / WANTED]"
        else
            "[Hungry]";
        const st_prio: LabelPriority = if (status_of(frame).village_arrest_made or status_of(frame).village_crime_active) .actor_alert else .actor_status;
        layout_resolver.submit(TextLabel.init(
            st,
            pt.x,
            pt.y,
            .below,
            ACTOR_SCREEN_RADIUS + 4,
            1,
            to_layout(d_col),
            .actor_status,
            st_prio,
        ));
    } else if (std.mem.eql(u8, name, "Audra") and (detect(frame).is_long_gallery_scene or detect(frame).is_locked_studio_scene)) {
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 180, .g = 83, .b = 58 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_circle(pt.x, pt.y - 8, 7, Color{ .r = 245, .g = 220, .b = 190 });
        layout_resolver.submit(TextLabel.init("Audra", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color{ .r = 254, .g = 215, .b = 170 }), .actor_name, .actor_name));
    } else if (std.mem.eql(u8, name, "Corin") and (detect(frame).is_long_gallery_scene or detect(frame).is_locked_studio_scene)) {
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 37, .g = 99, .b = 165 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_circle(pt.x + 10, pt.y - 4, 5, Color{ .r = 251, .g = 191, .b = 36 });
        layout_resolver.submit(TextLabel.init("Corin", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color{ .r = 147, .g = 197, .b = 253 }), .actor_name, .actor_name));
    } else if (std.mem.eql(u8, name, "Pell") and (detect(frame).is_long_gallery_scene or detect(frame).is_locked_studio_scene)) {
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 16, .g = 135, .b = 110 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_rect(pt.x - 8, pt.y - 12, 16, 5, Color{ .r = 226, .g = 232, .b = 240 });
        layout_resolver.submit(TextLabel.init("Pell", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color{ .r = 167, .g = 243, .b = 208 }), .actor_name, .actor_name));
        layout_resolver.submit(TextLabel.init(if (status_of(frame).long_gallery_pell_found) "[CAUGHT]" else "[HIDING]", pt.x, pt.y, .below, ACTOR_SCREEN_RADIUS + 4, 1, to_layout(if (status_of(frame).long_gallery_pell_found) Color{ .r = 248, .g = 113, .b = 113 } else Color{ .r = 167, .g = 243, .b = 208 }), .actor_status, .actor_status));
    } else if (std.mem.eql(u8, name, "Maren") and detect(frame).is_word_foundry_scene) {
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 217, .g = 119, .b = 6 });
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);
        w.fill_rect(pt.x - 8, pt.y + 2, 16, 8, Color{ .r = 90, .g = 60, .b = 35 });
        layout_resolver.submit(TextLabel.init("Maren", pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color{ .r = 253, .g = 230, .b = 138 }), .actor_name, .actor_name));
    } else if (detect(frame).is_cinder_table_scene and (std.mem.eql(u8, name, "Maren") or std.mem.eql(u8, name, "Ossic") or std.mem.eql(u8, name, "Ines"))) {
        const st = status_of(frame);
        const is_maren = std.mem.eql(u8, name, "Maren");
        const is_ossic = std.mem.eql(u8, name, "Ossic");
        const seat_id: u8 = if (is_maren) 1 else if (is_ossic) 2 else 3;
        const coat = if (is_maren)
            Color{ .r = 217, .g = 119, .b = 6 }
        else if (is_ossic)
            Color{ .r = 34, .g = 139, .b = 104 }
        else
            Color{ .r = 99, .g = 102, .b = 210 };
        w.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, coat);
        w.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, if (st.cinder_turn == seat_id) Color{ .r = 250, .g = 204, .b = 21 } else Color.white);
        layout_resolver.submit(TextLabel.init(name, pt.x, pt.y, .above, ACTOR_SCREEN_RADIUS + 4, 2, to_layout(Color.white), .actor_name, .actor_name));
        if (st.cinder_turn == seat_id) {
            layout_resolver.submit(TextLabel.init("[TURN]", pt.x, pt.y, .below, ACTOR_SCREEN_RADIUS + 4, 1, to_layout(Color{ .r = 250, .g = 204, .b = 21 }), .actor_status, .actor_alert));
        } else if (is_ossic and st.cinder_ossic_void) {
            layout_resolver.submit(TextLabel.init("[VOID CINDER]", pt.x, pt.y, .below, ACTOR_SCREEN_RADIUS + 4, 1, to_layout(Color{ .r = 251, .g = 146, .b = 60 }), .actor_status, .actor_status));
        }
    } else {
        return false;
    }
    return true;
}

fn walkway(w: *Canvas, frame: *const RenderFrame, p1: r.Point, p2: r.Point) bool {
    if (!detect(frame).is_yard_scene) return false;
    // In Garden: Stone flagstone garden path
    w.draw_line(p1.x, p1.y - 2, p2.x, p2.y - 2, Color{ .r = 135, .g = 120, .b = 100 });
    w.draw_line(p1.x, p1.y - 1, p2.x, p2.y - 1, Color{ .r = 195, .g = 180, .b = 155 });
    w.draw_line(p1.x, p1.y, p2.x, p2.y, Color{ .r = 195, .g = 180, .b = 155 });
    w.draw_line(p1.x, p1.y + 1, p2.x, p2.y + 1, Color{ .r = 195, .g = 180, .b = 155 });
    w.draw_line(p1.x, p1.y + 2, p2.x, p2.y + 2, Color{ .r = 135, .g = 120, .b = 100 });
    return true;
}

/// The spitting field has no visible paths: its marks are places to stand, not corridors.
fn shows_walkways(frame: *const RenderFrame) bool {
    return !detect(frame).is_spitting_scene;
}

const HINT_GOLD = Color{ .r = 250, .g = 204, .b = 21 };

fn footer(frame: *const RenderFrame) ?r.FooterHint {
    const sc = detect(frame);
    if (sc.is_spitting_scene) {
        return .{ .text = "[S]: Spit! | [C]: Conch | [D]: Treacle Cider | [P]: Pegs | [-]/[+]: Speed | [Space]: Pause | [< / >]: Scrub" };
    } else if (sc.is_tides_past_scene or sc.is_tides_present_scene or sc.is_tides_future_scene) {
        return .{ .text = "[1]: Ossie | [2]: Nell | [3]: Juno | [-]/[+]: Speed | [Space]: Pause | Send Item to Portrait", .color = HINT_GOLD };
    } else if (sc.is_lamp_point_scene or sc.is_wreckers_cellar_scene) {
        return .{ .text = "[L]: Lamp Point | [W]: Cellar | [1]: Hatch | [2]: Anchor | [-]/[+]: Speed | [Space]: Pause", .color = HINT_GOLD };
    } else if (sc.is_inn_scene or sc.is_yard_scene or sc.is_office_scene) {
        return .{ .text = "[I]: Inn | [Y]: Yard | [O]: Office | [-]/[+]: Speed | [Space]: Pause | [0-8]: Steps", .color = HINT_GOLD };
    } else if (sc.is_village_scene) {
        return .{ .text = "[S]: Theft | [F]: Feast | [G]: Tip | [-]/[+]: Speed | [Space/N]: Pause/Step | [< / >]: Scrub", .color = HINT_GOLD };
    } else if (sc.is_weathercock_attic_scene or sc.is_weathercock_customs_scene or sc.is_weathercock_hill_scene or status_of(frame).branch_active) {
        return .{ .text = "[V]: Follow the current | [-]/[+]: Speed | [Space]: Pause", .color = Color{ .r = 168, .g = 85, .b = 247 } };
    }
    return null;
}

// ---------------------------------------------------------------------------
// Sound (P32-02d, D-040): the proofs' music, scene-to-track rule, and effects
// ---------------------------------------------------------------------------

const audio = bespoke.audio;

/// The proofs' music tracks, in soundtrack order.
pub const Track = enum(u8) {
    tavern,
    cellar,
    spitting_contest,
    tidewalk,
    fencing_yard,
    lantern,
    net_loft,
    harbour_office,
    wreckers_cellar,
    three_tides,
    bell_tower,
    living_village,
    lamp_point,
    caustic_grog,
    saltmarket,
    weathercock,
    fire_escape,
    observatory,
    valerius,
    lamplighter,
    long_gallery,
    word_foundry,
    cinder_table,
};

/// The proofs' sound effects, in soundtrack order.
pub const Sfx = enum(u8) {
    horn,
    splash,
    sword_clash,
    whistle,
    bray,
    thud,
    well_splash,
    snip_shears,
    wood_chop,
    sizzle,
};

pub fn track(t: Track) u8 {
    return @intFromEnum(t);
}

pub fn sfx(s: Sfx) audio.Sound {
    return .{ .host = @intFromEnum(s) };
}

pub const soundtrack = audio.Soundtrack{
    .tracks = &TRACKS,
    .sfx = &SFX,
    .track_for_scene = track_for_scene,
};

const TRACKS = blk: {
    @setEvalBranchQuota(100_000);
    const tags = std.meta.tags(Track);
    var t: [tags.len]audio.Music = undefined;
    for (tags, 0..) |tag, i| {
        // Every proof track is arranged sections (P34-08, D-089), written in `music.zig`.
        const a = arranged(tag);
        t[i] = .{ .name = @tagName(tag), .sections = a.sections, .arrangement = a.arrangement };
    }
    break :blk t;
};

fn arranged(which: Track) music.Arranged {
    return switch (which) {
        .tavern => music.tavern,
        .cellar => music.cellar,
        .spitting_contest => music.spitting_contest,
        .tidewalk => music.tidewalk,
        .fencing_yard => music.fencing_yard,
        .lantern => music.lantern,
        .net_loft => music.net_loft,
        .harbour_office => music.harbour_office,
        .wreckers_cellar => music.wreckers_cellar,
        .three_tides => music.three_tides,
        .bell_tower => music.bell_tower,
        .living_village => music.living_village,
        .lamp_point => music.lamp_point,
        .caustic_grog => music.caustic_grog,
        .saltmarket => music.saltmarket,
        .weathercock => music.weathercock,
        .fire_escape => music.fire_escape,
        .observatory => music.observatory,
        .valerius => music.valerius,
        .lamplighter => music.lamplighter,
        .long_gallery => music.long_gallery,
        .word_foundry => music.word_foundry,
        .cinder_table => music.cinder_table,
    };
}

fn wave(source: anytype, shape: audio.Wave, weight: i32) audio.Term {
    return .{ .source = source, .shape = shape, .weight = weight };
}

const SFX = blk: {
    var t: [std.meta.tags(Sfx).len]audio.SfxPatch = undefined;
    // Two detuned saw voices: a ship's foghorn
    t[@intFromEnum(Sfx.horn)] = .{ .note1 = 38, .note2 = 45, .env = 30000, .decay = 3, .samples = 11000, .terms = &.{ wave(.osc1, .saw, 1), wave(.osc2, .saw, 1) }, .mix = .{ .shift = 1 } };
    // Falling bubble over noise
    t[@intFromEnum(Sfx.splash)] = .{ .note1 = 72, .sweep = -6000, .env = 28000, .decay = 3, .samples = 9000, .terms = &.{ .{ .source = .noise, .weight = 2 }, wave(.osc1, .triangle, 1) }, .mix = .{ .div = 3 } };
    // Inharmonic ring (C7 x F#7) with noise
    t[@intFromEnum(Sfx.sword_clash)] = .{ .note1 = 84, .note2 = 90, .env = 32000, .decay = 6, .samples = 5500, .terms = &.{ .{ .source = .ring }, .{ .source = .noise } }, .mix = .{ .shift = 1 } };
    // Rising slide whistle
    t[@intFromEnum(Sfx.whistle)] = .{ .note1 = 60, .sweep = 3500, .env = 22000, .decay = 2, .samples = 11000, .terms = &.{wave(.osc1, .triangle, 1)} };
    // Dual saw/pulse bray alternating C4 and Eb4 (P20-03, D-023)
    t[@intFromEnum(Sfx.bray)] = .{ .note1 = 60, .note2 = 63, .duty = 0x60000000, .sweep = 150, .env = 30000, .decay = 3, .samples = 9000, .step_samples = 1200, .steps = &.{ .{ .note = 63, .samples = 1200 }, .{ .note = 60, .samples = 1200 } }, .loop = true, .terms = &.{ wave(.osc1, .saw, 1), wave(.osc2, .pulse, 1) }, .mix = .{ .shift = 1 } };
    // Heavy headbutt impact with a fast pitch drop (P20-03, D-023)
    t[@intFromEnum(Sfx.thud)] = .{ .note1 = 40, .sweep = -1800, .env = 32000, .decay = 20, .samples = 1600, .terms = &.{ .{ .source = .noise }, wave(.osc1, .triangle, 3) }, .mix = .{ .shift = 2 } };
    // Downward swirling flush (P21-03, D-025)
    t[@intFromEnum(Sfx.well_splash)] = .{ .note1 = 64, .sweep = -120, .env = 28000, .decay = 2, .samples = 18000, .terms = &.{ .{ .source = .noise }, wave(.osc1, .saw, 1) }, .mix = .{ .shift = 1 } };
    // Sharp metallic snip (P21-03, D-025)
    t[@intFromEnum(Sfx.snip_shears)] = .{ .note1 = 84, .duty = 0x40000000, .sweep = -1200, .env = 26000, .decay = 18, .samples = 2200, .terms = &.{ wave(.osc1, .pulse, 1), .{ .source = .noise } }, .mix = .{ .shift = 1 } };
    // Axe on timber (P21-03, D-025)
    t[@intFromEnum(Sfx.wood_chop)] = .{ .note1 = 36, .sweep = -2200, .env = 32000, .decay = 24, .samples = 2000, .terms = &.{ .{ .source = .noise, .weight = 2 }, wave(.osc1, .triangle, 2) }, .mix = .{ .shift = 2 } };
    // Corrosive hiss: noise over a bubbling saw tone (P23-03)
    t[@intFromEnum(Sfx.sizzle)] = .{ .note1 = 66, .sweep = 900, .env = 24000, .decay = 4, .samples = 7000, .terms = &.{ .{ .source = .noise, .weight = 3 }, wave(.osc1, .saw, 1) }, .mix = .{ .div = 4 } };
    break :blk t;
};

fn track_for_scene(scene_name: []const u8) ?u8 {
    if (scene_name.len == 0) return null;

    // Checked first: later substrings ("Sanctuary", "Courtyard") belong to other slices.
    if (std.mem.indexOf(u8, scene_name, "Bell Tower") != null) return track(.bell_tower);

    if (std.mem.indexOf(u8, scene_name, "Spitting") != null or
        std.mem.indexOf(u8, scene_name, "Pip") != null or
        std.mem.indexOf(u8, scene_name, "Spit") != null)
    {
        return track(.spitting_contest);
    } else if (std.mem.indexOf(u8, scene_name, "Tidewalk") != null) {
        return track(.tidewalk);
    } else if (std.mem.indexOf(u8, scene_name, "Fencing Yard") != null) {
        return track(.fencing_yard);
    } else if (std.mem.indexOf(u8, scene_name, "Drowned Lantern") != null) {
        return track(.lantern);
    } else if (std.mem.eql(u8, scene_name, "Wreckers Cellar")) {
        return track(.wreckers_cellar);
    } else if (std.mem.indexOf(u8, scene_name, "Cellar") != null) {
        return track(.cellar);
    } else if (std.mem.indexOf(u8, scene_name, "Tavern") != null or
        std.mem.indexOf(u8, scene_name, "Common") != null)
    {
        return track(.tavern);
    } else if (std.mem.eql(u8, scene_name, "Living Village")) {
        return track(.living_village);
    } else if (std.mem.eql(u8, scene_name, "Lamp Point")) {
        return track(.lamp_point);
    } else if (std.mem.eql(u8, scene_name, "Saltglass Stockade")) {
        return track(.caustic_grog);
    } else if (std.mem.eql(u8, scene_name, "Saltmarket")) {
        return track(.saltmarket);
    } else if (std.mem.eql(u8, scene_name, "Wren's Attic") or
        std.mem.eql(u8, scene_name, "The Customs House") or
        std.mem.eql(u8, scene_name, "Beacon Hill"))
    {
        return track(.weathercock);
    } else if (std.mem.indexOf(u8, scene_name, "Hollin Keep") != null) {
        return track(.fire_escape);
    } else if (std.mem.indexOf(u8, scene_name, "Larkspur") != null) {
        return track(.observatory);
    } else if (std.mem.eql(u8, scene_name, "Greyhold Store") or
        std.mem.eql(u8, scene_name, "Greyhold Gate"))
    {
        return track(.valerius);
    } else if (std.mem.eql(u8, scene_name, "Tallow Lane") or
        std.mem.eql(u8, scene_name, "Market Steps"))
    {
        return track(.lamplighter);
    } else if (std.mem.eql(u8, scene_name, "Long Gallery") or
        std.mem.eql(u8, scene_name, "Locked Studio"))
    {
        return track(.long_gallery);
    } else if (std.mem.eql(u8, scene_name, "TheWordFoundry")) {
        return track(.word_foundry);
    } else if (std.mem.eql(u8, scene_name, "TheCinderTable")) {
        return track(.cinder_table);
    } else if (std.mem.eql(u8, scene_name, "Inn Landing") or
        std.mem.eql(u8, scene_name, "Net Loft Yard") or
        std.mem.indexOf(u8, scene_name, "Garden") != null or
        std.mem.indexOf(u8, scene_name, "Courtyard") != null or
        std.mem.indexOf(u8, scene_name, "Corridor") != null)
    {
        return track(.net_loft);
    } else if (std.mem.eql(u8, scene_name, "Harbour Office")) {
        return track(.harbour_office);
    } else if (std.mem.eql(u8, scene_name, "Charter Yard") or
        std.mem.eql(u8, scene_name, "Brine's Boarding House") or
        std.mem.eql(u8, scene_name, "Gull Roost"))
    {
        return track(.three_tides);
    }

    return track(.tavern);
}

// ---------------------------------------------------------------------------
// Status (P32-03b, D-041): what the proof art shows about puzzle progress
// ---------------------------------------------------------------------------

pub const VillagerDrive = struct {
    entity: bespoke.EntityId = .none,
    name: [16]u8 = @as([16]u8, @splat(0)),
    name_len: u8 = 0,
    hunger: u8 = 0,
    energy: u8 = 0,
    gold: u16 = 0,
    activity: u8 = 0,
    knows_rumor: bool = false,
    is_witness: bool = false,
    is_arrested: bool = false,

    pub fn get_name(self: *const VillagerDrive) []const u8 {
        return self.name[0..self.name_len];
    }
};

/// A directed social or emergence edge for the live Social Graph HUD (P18-02, P18-03, D-021).
pub const SocialEdge = struct {
    from_name: [16]u8 = @as([16]u8, @splat(0)),
    from_len: u8 = 0,
    to_name: [16]u8 = @as([16]u8, @splat(0)),
    to_len: u8 = 0,
    /// 0 = Friend, 1 = Grudge/Rival, 2 = KnowsRumor, 3 = WarrantFor, 4 = Arrested
    kind: u8 = 0,

    pub fn get_from(self: *const SocialEdge) []const u8 {
        return self.from_name[0..self.from_len];
    }
    pub fn get_to(self: *const SocialEdge) []const u8 {
        return self.to_name[0..self.to_len];
    }
};

/// The proofs' status block, carried in `RenderFrame.host_status_bytes`. Every field is valid
/// at zero, which is how a frame's block starts.
pub const Status = struct {
    cheese_holder: bespoke.EntityId = .none,
    charmed_target: bespoke.EntityId = .none,
    spit_is_thick: bool = false,
    pegs_tampered: bool = false,
    wind_blowing: bool = false,
    judge_distracted: bool = false,
    gap_taped: bool = false,
    gap_has_fur: bool = false,
    dog_startled: bool = false,
    dog_fur_collected: bool = false,
    tamsin_disguised: bool = false,
    berth_taken: bool = false,
    donkey_tangled: bool = false,
    donkey_charging: bool = false,
    donkey_retreating: bool = false,
    tamsin_knocked_down: bool = false,
    anchor_moved: bool = false,
    tides_tree_felled: bool = false,
    tides_port_aged: bool = false,
    tides_well_charged: bool = false,
    tides_banner_sewn: bool = false,
    tides_juno_freed: bool = false,
    tides_juno_disguised: bool = false,
    tides_puzzle_solved: bool = false,
    branch_active: bool = false,
    branch_collapsed: bool = false,
    weathercock_flooded: bool = false,
    weathercock_note_delivered: bool = false,
    keystone_converged: bool = false,
    keystone_returned: bool = false,
    weathercock_solved: bool = false,
    bell_brazier_lit: bool = false,
    bell_chain_loosed: bool = false,
    bell_fork_taken: bool = false,
    bell_ringing: bool = false,
    bell_beacon_lit: bool = false,
    village_crime_active: bool = false,
    village_warrant_active: bool = false,
    village_arrest_made: bool = false,
    branch_countdown: [16]u8 = @as([16]u8, @splat(0)),
    branch_countdown_len: u8 = 0,
    /// Castle Fire Escape (P25-03): one attribute mask per gallery cell, bit n set when
    /// `grid.Attribute` n holds, and whether the hidden door has been found.
    gallery_cells: [GALLERY_CELLS]u8 = @as([GALLERY_CELLS]u8, @splat(0)),
    gallery_door_revealed: bool = false,
    villager_drives: [8]VillagerDrive = @as([8]VillagerDrive, @splat(.{})),
    villager_drive_count: usize = 0,
    social_edges: [16]SocialEdge = @as([16]SocialEdge, @splat(.{})),
    social_edge_count: usize = 0,
    /// The Lamplighter's Round (P46-05): which street lamps burn, so its theme draws the lit
    /// frame of the imported lamp sheet.
    lane_lamp_lit: bool = false,
    steps_lamp_lit: bool = false,
    /// Mrs Jessop nests in the market lamp until a thimble moves her.
    jackdaw_nesting: bool = false,
    /// The Long Gallery (P44-06): whether Corin has cornered Pell next door.
    long_gallery_pell_found: bool = false,
    /// The Word Foundry (P44-04): learned lexicon word bitmask and crucible states.
    foundry_known_mask: u8 = 0,
    foundry_glowing: bool = false,
    foundry_tempered: bool = false,
    /// The Cinder Table (P44-05): private hands, played card log (1..12), turn, led suit, void.
    cinder_hands: [3]u8 = .{ 0, 0, 0 },
    cinder_played: [12]u8 = @as([12]u8, @splat(0)),
    cinder_played_count: u8 = 0,
    cinder_turn: u8 = 0,
    cinder_suit_led: u8 = 0,
    cinder_ossic_void: bool = false,

    pub fn countdown(self: *const Status) []const u8 {
        return self.branch_countdown[0..self.branch_countdown_len];
    }
};

pub fn status_of(frame: *const RenderFrame) *const Status {
    return frame.host_status(Status);
}

/// Shows the branch-world collapse countdown (The Copper Weathercock sets it every tick).
pub fn set_countdown(bridge: *bespoke.DisplayBridge, text: []const u8) void {
    const status = bridge.back_buffer.host_status_mut(Status);
    const len = @min(text.len, status.branch_countdown.len);
    @memcpy(status.branch_countdown[0..len], text[0..len]);
    status.branch_countdown_len = @intCast(len);
    status.branch_active = true;
}

/// Sets the collapse fail-state on both buffers, so it shows before the next capture.
pub fn set_collapsed(bridge: *bespoke.DisplayBridge, collapsed: bool) void {
    bridge.back_buffer.host_status_mut(Status).branch_collapsed = collapsed;
    bridge.front_buffer.host_status_mut(Status).branch_collapsed = collapsed;
}

/// Shows a branch world's countdown and expiry on both frame buffers (P35-07), so neither
/// buffer drops it on the next swap; the window and the browser deck share it.
pub fn show_branch(bridge: *bespoke.DisplayBridge, hypervisor: *const bespoke.TemporalHypervisor) void {
    var buf: [16]u8 = undefined;
    const text = bespoke.format_countdown(hypervisor.ticks_remaining(), &buf);
    for ([_]*bespoke.RenderFrame{ &bridge.back_buffer, &bridge.front_buffer }) |frame| {
        const st = frame.host_status_mut(Status);
        const len = @min(text.len, st.branch_countdown.len);
        @memcpy(st.branch_countdown[0..len], text[0..len]);
        st.branch_countdown_len = @intCast(len);
        st.branch_active = hypervisor.branch_active;
        st.branch_collapsed = hypervisor.collapse_state == .budget_expired;
    }
}

/// Reads the gallery grid's cell facts by the names its script uses (P25-03).
fn nesting(world: *const bespoke.World) bool {
    const bird = world.lookup_entity("Jackdaw") orelse return false;
    const lamp = world.lookup_entity("StepsLamp") orelse return false;
    const rel = world.lookup_relation("Nesting") orelse return false;
    return world.find_first(bird, rel, lamp.to_int()) != null;
}

fn lit(world: *const bespoke.World, lamp: []const u8) bool {
    const id = world.lookup_entity(lamp) orelse return false;
    const rel = world.lookup_relation("Lit") orelse return false;
    return world.find_first(id, rel, null) != null;
}

fn capture_gallery(world: *const bespoke.World, st: *Status) void {
    st.gallery_cells = @as([GALLERY_CELLS]u8, @splat(0));
    st.gallery_door_revealed = false;
    const floor = world.lookup_entity("GalleryFloor") orelse return;
    inline for (comptime std.meta.tags(bespoke.grid.Attribute)) |attribute| {
        if (world.lookup_relation(attribute.relation_name())) |rel| {
            for (&st.gallery_cells, 0..) |*mask, i| {
                if (world.has_fact(floor, rel, @intCast(i))) mask.* |= @as(u8, 1) << @intCast(@intFromEnum(attribute));
            }
        }
    }
    // The same rule as the proof host: the door shows once the tapestry beside it (cell 4)
    // has caught and stopped being flammable.
    st.gallery_door_revealed = !gallery_has(st, 4, .flammable);
}

fn gallery_has(st: *const Status, i: usize, attribute: bespoke.grid.Attribute) bool {
    return st.gallery_cells[i] & (@as(u8, 1) << @intCast(@intFromEnum(attribute))) != 0;
}

fn render_long_gallery(w: *Canvas, frame: *const RenderFrame) void {
    const st = status_of(frame);
    const floor_y = world_to_screen(0, 6, w.width, w.height).y;
    const left = world_to_screen(-4, 0, w.width, w.height).x;
    const right = world_to_screen(44, 0, w.width, w.height).x;
    w.fill_rect(0, 0, w.width, w.height, Color{ .r = 20, .g = 22, .b = 30 });
    w.fill_rect(left, 136, right - left, floor_y - 136, Color{ .r = 46, .g = 50, .b = 62 });
    w.fill_rect(left, 276, right - left, floor_y - 276, Color{ .r = 68, .g = 52, .b = 38 });
    w.fill_rect(left, floor_y, right - left, 18, Color{ .r = 92, .g = 68, .b = 42 });
    w.draw_rect_outline(left, 136, right - left, floor_y - 136, Color{ .r = 88, .g = 96, .b = 116 });
    // Gilt paintings on gallery wall
    for ([_]i32{ left + 60, left + 260, left + 460 }) |px| {
        w.fill_rect(px, 164, 120, 84, Color{ .r = 160, .g = 124, .b = 58 });
        w.fill_rect(px + 8, 172, 104, 68, Color{ .r = 34, .g = 56, .b = 78 });
        w.fill_circle(px + 54, 206, 16, Color{ .r = 217, .g = 154, .b = 76 });
    }
    // Locked Studio archway and lit transom window at far right
    const arch_x = right - 180;
    w.fill_rect(arch_x, 160, 120, floor_y - 160, Color{ .r = 24, .g = 28, .b = 40 });
    w.draw_rect_outline(arch_x, 160, 120, floor_y - 160, Color{ .r = 148, .g = 120, .b = 70 });
    w.fill_rect(arch_x + 16, 176, 88, 38, Color{ .r = 56, .g = 110, .b = 155 });
    w.draw_text("TRANSOM", arch_x + 28, 191, 1, Color{ .r = 224, .g = 242, .b = 254 });
    w.draw_text("LOCKED", arch_x + 30, 260, 2, Color{ .r = 200, .g = 180, .b = 150 });
    w.draw_text("THE LONG GALLERY", left + 12, 106, 2, Color{ .r = 253, .g = 230, .b = 138 });
    if (st.long_gallery_pell_found) {
        w.draw_text("NEXT DOOR: PELL CORNERED AT EASEL  [PRESS V TO WATCH]", left + 280, 110, 1, Color{ .r = 248, .g = 113, .b = 113 });
    } else {
        w.draw_text("NEXT DOOR: CORIN PURSUING PELL  [PRESS V TO WATCH]", left + 280, 110, 1, Color{ .r = 147, .g = 197, .b = 253 });
    }
}

fn render_locked_studio(w: *Canvas, frame: *const RenderFrame) void {
    const st = status_of(frame);
    const floor_y = world_to_screen(0, 6, w.width, w.height).y;
    const left = world_to_screen(-4, 0, w.width, w.height).x;
    const right = world_to_screen(44, 0, w.width, w.height).x;
    w.fill_rect(0, 0, w.width, w.height, Color{ .r = 12, .g = 18, .b = 28 });
    w.fill_rect(left, 136, right - left, floor_y - 136, Color{ .r = 32, .g = 42, .b = 58 });
    w.fill_rect(left, floor_y, right - left, 18, Color{ .r = 58, .g = 62, .b = 72 });
    // Skylight panes and moonlight shafts
    w.fill_rect(left + 120, 148, 280, 72, Color{ .r = 72, .g = 116, .b = 160 });
    w.draw_rect_outline(left + 120, 148, 280, 72, Color{ .r = 148, .g = 163, .b = 184 });
    w.draw_line(left + 260, 148, left + 260, 220, Color{ .r = 32, .g = 42, .b = 58 });
    w.draw_rect_outline(left - 6, 98, right - left + 12, floor_y - 76, Color{ .r = 212, .g = 175, .b = 55 });
    w.draw_text("WATCHING: LOCKED STUDIO (READ-ONLY)", left + 12, 108, 2, Color{ .r = 147, .g = 197, .b = 253 });
    if (st.long_gallery_pell_found) {
        w.draw_text("CORIN CAUGHT PELL  [PRESS V TO RETURN]", left + 560, 112, 1, Color{ .r = 251, .g = 191, .b = 36 });
    } else {
        w.draw_text("AGENDA ACTIVE: CORIN CROSSING TO CORNER  [PRESS V TO RETURN]", left + 490, 112, 1, Color{ .r = 167, .g = 243, .b = 208 });
    }
}

fn render_word_foundry(w: *Canvas, frame: *const RenderFrame) void {
    const st = status_of(frame);
    const floor_y = world_to_screen(0, 6, w.width, w.height).y;
    const left = world_to_screen(-4, 0, w.width, w.height).x;
    const right = world_to_screen(44, 0, w.width, w.height).x;
    w.fill_rect(0, 0, w.width, w.height, Color{ .r = 22, .g = 16, .b = 14 });
    w.fill_rect(left, 130, right - left, floor_y - 130, Color{ .r = 46, .g = 36, .b = 32 });
    var row: i32 = 160;
    while (row < floor_y) : (row += 32) w.draw_line(left, row, right, row, Color{ .r = 34, .g = 26, .b = 24 });
    w.fill_rect(left, floor_y, right - left, 18, Color{ .r = 68, .g = 56, .b = 50 });
    w.draw_rect_outline(left, 130, right - left, floor_y - 130, Color{ .r = 110, .g = 86, .b = 70 });
    w.draw_text("THE WORD FOUNDRY", left + 12, 102, 2, Color{ .r = 251, .g = 191, .b = 36 });
    const c_label = if (st.foundry_tempered) "CRUCIBLE: TEMPERED (QUENCHED)" else if (st.foundry_glowing) "CRUCIBLE: GLOWING (KINDLED)" else "CRUCIBLE: COLD IRON";
    const c_col = if (st.foundry_tempered) Color{ .r = 125, .g = 211, .b = 252 } else if (st.foundry_glowing) Color{ .r = 251, .g = 191, .b = 36 } else Color.hud_subtext;
    w.draw_text(c_label, right - 330, 106, 1, c_col);

    // Foundry Lexicon stone board in upper center
    const bx = left + 130;
    const by: i32 = 142;
    const bw: i32 = 600;
    const bh: i32 = 88;
    w.fill_rect(bx, by, bw, bh, Color{ .r = 28, .g = 24, .b = 24 });
    w.draw_rect_outline(bx, by, bw, bh, Color{ .r = 180, .g = 135, .b = 75 });
    w.draw_text("FOUNDRY LEXICON  (POWER + ELEMENT + FORM)", bx + 16, by + 10, 1, Color{ .r = 214, .g = 198, .b = 170 });
    const rows = [_]struct { title: []const u8, a: []const u8, a_bit: u3, b: []const u8, b_bit: u3 }{
        .{ .title = "POWER:  ", .a = "Spark", .a_bit = 0, .b = "Forge", .b_bit = 1 },
        .{ .title = "ELEMENT:", .a = "Ember", .a_bit = 2, .b = "Water", .b_bit = 3 },
        .{ .title = "FORM:   ", .a = "Bolt", .a_bit = 4, .b = "Ward", .b_bit = 5 },
    };
    for (rows, 0..) |r_info, i| {
        const ry = by + 30 + @as(i32, @intCast(i)) * 18;
        w.draw_text(r_info.title, bx + 18, ry, 1, Color.hud_subtext);
        const knows_a = (st.foundry_known_mask & (@as(u8, 1) << r_info.a_bit)) != 0;
        const knows_b = (st.foundry_known_mask & (@as(u8, 1) << r_info.b_bit)) != 0;
        w.draw_text(if (knows_a) r_info.a else "-----", bx + 110, ry, 1, if (knows_a) Color{ .r = 250, .g = 204, .b = 21 } else Color{ .r = 100, .g = 94, .b = 90 });
        w.draw_text(if (knows_b) r_info.b else "-----", bx + 200, ry, 1, if (knows_b) Color{ .r = 250, .g = 204, .b = 21 } else Color{ .r = 100, .g = 94, .b = 90 });
    }
    w.draw_text("Look at Bellows, ColdHearth,", bx + 310, by + 32, 1, Color{ .r = 226, .g = 232, .b = 240 });
    w.draw_text("PatternBook; Use Crucible or [C].", bx + 310, by + 50, 1, Color{ .r = 226, .g = 232, .b = 240 });
}

fn cinder_card_name(code: u8) []const u8 {
    return switch (code) {
        1 => "Salt 1",
        2 => "Salt 2",
        3 => "Salt 3",
        4 => "Salt 4",
        5 => "Reed 1",
        6 => "Reed 2",
        7 => "Reed 3",
        8 => "Reed 4",
        9 => "Cinder 1",
        10 => "Cinder 2",
        11 => "Cinder 3",
        12 => "Cinder 4",
        else => "--",
    };
}

fn cinder_card_colors(code: u8, active: bool) struct { bg: Color, border: Color, text: Color } {
    if (!active) return .{
        .bg = Color{ .r = 28, .g = 28, .b = 32 },
        .border = Color{ .r = 68, .g = 68, .b = 76 },
        .text = Color{ .r = 110, .g = 110, .b = 120 },
    };
    return switch (code) {
        1...4 => .{ .bg = Color{ .r = 38, .g = 48, .b = 64 }, .border = Color{ .r = 226, .g = 232, .b = 240 }, .text = Color{ .r = 248, .g = 250, .b = 252 } },
        5...8 => .{ .bg = Color{ .r = 20, .g = 52, .b = 40 }, .border = Color{ .r = 74, .g = 222, .b = 128 }, .text = Color{ .r = 187, .g = 247, .b = 208 } },
        9...12 => .{ .bg = Color{ .r = 64, .g = 30, .b = 18 }, .border = Color{ .r = 251, .g = 146, .b = 60 }, .text = Color{ .r = 254, .g = 215, .b = 170 } },
        else => .{ .bg = Color{ .r = 28, .g = 28, .b = 32 }, .border = Color{ .r = 68, .g = 68, .b = 76 }, .text = Color.hud_subtext },
    };
}

fn draw_cinder_chip(w: *Canvas, x: i32, y: i32, cw: i32, code: u8, held: bool) void {
    const col = cinder_card_colors(code, held);
    w.fill_rect(x, y, cw, 18, col.bg);
    w.draw_rect_outline(x, y, cw, 18, col.border);
    w.draw_text(cinder_card_name(code), x + 6, y + 5, 1, col.text);
}

fn render_cinder_table(w: *Canvas, frame: *const RenderFrame) void {
    const st = status_of(frame);
    const floor_y = world_to_screen(0, 6, w.width, w.height).y;
    const left = world_to_screen(-4, 0, w.width, w.height).x;
    const right = world_to_screen(44, 0, w.width, w.height).x;
    w.fill_rect(0, 0, w.width, w.height, Color{ .r = 24, .g = 18, .b = 18 });
    w.fill_rect(left, 118, right - left, floor_y - 118, Color{ .r = 44, .g = 34, .b = 32 });
    w.fill_rect(left, floor_y, right - left, 18, Color{ .r = 78, .g = 56, .b = 36 });
    w.draw_rect_outline(left, 118, right - left, floor_y - 118, Color{ .r = 120, .g = 90, .b = 60 });
    w.draw_text("THE CINDER TABLE  (PRIVATE HANDS & PUBLIC VOIDS)", left + 12, 98, 2, Color{ .r = 251, .g = 191, .b = 36 });
    const suit_str = switch (st.cinder_suit_led) {
        1 => "SUIT LED: SALT",
        2 => "SUIT LED: REED",
        3 => "SUIT LED: CINDER",
        else => "SUIT LED: NONE",
    };
    w.draw_text(suit_str, right - 220, 102, 1, Color{ .r = 253, .g = 230, .b = 138 });

    // Three private-hand panels along the upper wall (y = 124..190)
    const seats = [_]struct { name: []const u8, cards: [4]u8, id: u8 }{
        .{ .name = "MAREN HAND", .cards = .{ 1, 9, 10, 2 }, .id = 1 },
        .{ .name = "OSSIC HAND", .cards = .{ 3, 5, 6, 7 }, .id = 2 },
        .{ .name = "INES HAND", .cards = .{ 4, 11, 12, 8 }, .id = 3 },
    };
    const panel_w: i32 = 276;
    for (seats, 0..) |seat, s_idx| {
        const px = left + 12 + @as(i32, @intCast(s_idx)) * (panel_w + 14);
        const py: i32 = 124;
        const is_turn = st.cinder_turn == seat.id;
        w.fill_rect(px, py, panel_w, 64, Color{ .r = 26, .g = 22, .b = 24 });
        w.draw_rect_outline(px, py, panel_w, 64, if (is_turn) Color{ .r = 250, .g = 204, .b = 21 } else Color{ .r = 88, .g = 76, .b = 68 });
        w.draw_text(seat.name, px + 8, py + 7, 1, if (is_turn) Color{ .r = 250, .g = 204, .b = 21 } else Color{ .r = 226, .g = 232, .b = 240 });
        if (seat.id == 2 and st.cinder_ossic_void) {
            w.draw_text("VOID CINDER", px + 168, py + 7, 1, Color{ .r = 251, .g = 146, .b = 60 });
        } else if (is_turn) {
            w.draw_text("TURN", px + 228, py + 7, 1, Color{ .r = 250, .g = 204, .b = 21 });
        }
        for (seat.cards, 0..) |code, c_idx| {
            const held = (st.cinder_hands[s_idx] & (@as(u8, 1) << @as(u3, @intCast(c_idx)))) != 0;
            const cx = px + 8 + @as(i32, @intCast(c_idx % 2)) * 132;
            const cy = py + 22 + @as(i32, @intCast(c_idx / 2)) * 20;
            draw_cinder_chip(w, cx, cy, 124, code, held);
        }
    }

    // Center 4-round trick board (y = 196..278)
    const tx = left + 26;
    const ty: i32 = 196;
    const tw: i32 = right - left - 52;
    w.fill_rect(tx, ty, tw, 82, Color{ .r = 24, .g = 46, .b = 36 });
    w.draw_rect_outline(tx, ty, tw, 82, Color{ .r = 148, .g = 112, .b = 64 });
    const round_labels = [_][]const u8{ "ROUND 1", "ROUND 2", "ROUND 3", "ROUND 4" };
    for (0..4) |r_idx| {
        const rx = tx + 10 + @as(i32, @intCast(r_idx)) * 198;
        w.draw_text(round_labels[r_idx], rx, ty + 6, 1, Color{ .r = 214, .g = 211, .b = 209 });
        for (0..3) |p_idx| {
            const play_i = r_idx * 3 + p_idx;
            const cy = ty + 20 + @as(i32, @intCast(p_idx)) * 20;
            const who = switch (p_idx) {
                0 => "M:",
                1 => "O:",
                else => "I:",
            };
            w.draw_text(who, rx, cy + 5, 1, Color.hud_subtext);
            if (play_i < st.cinder_played_count) {
                draw_cinder_chip(w, rx + 22, cy, 126, st.cinder_played[play_i], true);
            } else {
                w.draw_rect_outline(rx + 22, cy, 126, 18, Color{ .r = 52, .g = 76, .b = 64 });
            }
        }
    }
}

/// Greyhold (P45-06): the garrison store in winter, with the door to the snow on the left and
/// the hearth on the right, or the gate in spring, with the wall between the gatehouse and the
/// road. The floor line sits just under the marks at world y 4 and well above the message band.
fn render_greyhold(w: *Canvas, spring: bool) void {
    const floor_y = world_to_screen(0, 6, w.width, w.height).y;
    const left = world_to_screen(0, 0, w.width, w.height).x;
    const right = world_to_screen(40, 0, w.width, w.height).x;
    const door_x = world_to_screen(4, 0, w.width, w.height).x;
    const hearth_x = world_to_screen(36, 0, w.width, w.height).x;
    if (!spring) {
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 18, .g = 16, .b = 20 });
        // Stone walls and a timber floor.
        w.fill_rect(left, 150, right - left, floor_y - 150, Color{ .r = 62, .g = 58, .b = 56 });
        var course: i32 = 178;
        while (course < floor_y) : (course += 28) w.draw_line(left, course, right, course, Color{ .r = 44, .g = 41, .b = 40 });
        w.fill_rect(left, floor_y, right - left, 20, Color{ .r = 84, .g = 60, .b = 38 });
        // The doorway shows the snow outside.
        w.fill_rect(door_x - 30, 250, 60, floor_y - 250, Color{ .r = 200, .g = 214, .b = 228 });
        w.draw_rect_outline(door_x - 30, 250, 60, floor_y - 250, Color{ .r = 40, .g = 30, .b = 22 });
        var flake: i32 = 0;
        while (flake < 12) : (flake += 1) w.fill_rect(door_x - 26 + @mod(flake * 17, 52), 258 + @mod(flake * 29, floor_y - 270), 2, 2, Color{ .r = 255, .g = 255, .b = 255 });
        // Store shelves, mostly bare, with a few loaves.
        const shelf_x = world_to_screen(14, 0, w.width, w.height).x;
        for ([_]i32{ 200, 250 }) |shelf_y| {
            w.fill_rect(shelf_x, shelf_y, 220, 8, Color{ .r = 104, .g = 76, .b = 48 });
        }
        for ([_]i32{ 0, 1, 2 }) |i| w.fill_circle(shelf_x + 30 + i * 70, 192, 9, Color{ .r = 170, .g = 132, .b = 80 });
        // The hearth glows behind Brann.
        w.fill_rect(hearth_x - 40, 300, 80, floor_y - 300, Color{ .r = 48, .g = 44, .b = 42 });
        w.fill_rect(hearth_x - 26, 340, 52, floor_y - 340, Color{ .r = 20, .g = 14, .b = 12 });
        w.fill_circle(hearth_x, floor_y - 16, 14, Color{ .r = 234, .g = 120, .b = 40 });
        w.fill_circle(hearth_x, floor_y - 24, 8, Color{ .r = 250, .g = 204, .b = 21 });
        w.draw_text("GREYHOLD - THE GARRISON STORE, IN THE HARD WINTER", left + 12, 116, 2, Color{ .r = 214, .g = 211, .b = 209 });
    } else {
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 150, .g = 196, .b = 228 });
        // Hills, the fort's wall, and the gatehouse; the road runs off to the right.
        w.fill_rect(0, floor_y - 40, w.width, w.height - floor_y + 40, Color{ .r = 96, .g = 150, .b = 78 });
        w.fill_rect(left, 220, right - left - 120, floor_y - 220, Color{ .r = 128, .g = 124, .b = 116 });
        var merlon: i32 = left;
        while (merlon < right - 120) : (merlon += 40) w.fill_rect(merlon, 200, 24, 20, Color{ .r = 128, .g = 124, .b = 116 });
        w.fill_rect(door_x - 44, 170, 88, floor_y - 170, Color{ .r = 108, .g = 104, .b = 98 });
        w.fill_rect(door_x - 22, 300, 44, floor_y - 300, Color{ .r = 64, .g = 44, .b = 28 });
        w.fill_rect(right - 120, floor_y - 6, 120 + w.width - right, 16, Color{ .r = 170, .g = 150, .b = 112 });
        w.fill_circle(right - 60, 120, 30, Color{ .r = 250, .g = 230, .b = 140 });
        w.draw_text("GREYHOLD - THE GATE, IN SPRING", left + 12, 116, 2, Color{ .r = 30, .g = 41, .b = 59 });
    }
}

/// The Larkspur Observatory (P33-03): a night sky with the dome, over two floors whose rows
/// match the proof's mark layout (public floor above, working floor below).
fn render_observatory(w: *Canvas) void {
    w.fill_rect(0, 0, w.width, w.height, Color{ .r = 8, .g = 12, .b = 30 });
    var star: i32 = 0;
    while (star < 40) : (star += 1) {
        w.fill_rect(@mod(star * 211, w.width), 60 + @mod(star * 97, 80), 2, 2, Color{ .r = 226, .g = 232, .b = 240 });
    }
    // The script's `LarkspurPlan` grid: six 6-unit cells per floor, public floor on top. The
    // plan stops above the message band, so the working floor's room names stay readable
    // while the log holds two or three rows (D-123).
    const left = world_to_screen(0, 0, w.width, w.height).x;
    const right = world_to_screen(36, 0, w.width, w.height).x;
    const upper = world_to_screen(0, 0, w.width, w.height).y;
    const middle = world_to_screen(0, 6, w.width, w.height).y;
    const lower = world_to_screen(0, 12, w.width, w.height).y;
    // The dome rises above the Dome room's column.
    const dome = world_to_screen(27, 0, w.width, w.height);
    w.fill_circle(dome.x, upper - 10, 70, Color{ .r = 148, .g = 163, .b = 184 });
    w.fill_rect(dome.x - 6, upper - 80, 12, 70, Color{ .r = 30, .g = 41, .b = 59 });
    w.fill_rect(left, upper, right - left, middle - upper, Color{ .r = 51, .g = 65, .b = 85 });
    w.fill_rect(left, middle, right - left, lower - middle, Color{ .r = 41, .g = 37, .b = 36 });
    w.draw_rect_outline(left, upper, right - left, lower - upper, Color{ .r = 100, .g = 116, .b = 139 });
    w.draw_line(left, middle, right, middle, Color{ .r = 100, .g = 116, .b = 139 });
    w.draw_text("LARKSPUR OBSERVATORY - THE NIGHT PLATE 41 VANISHED", left + 12, upper - 34, 2, Color{ .r = 191, .g = 219, .b = 254 });
    // The floor names sit beside the plan, not inside the short bands where a person's name
    // would print over them; each legend line is centred on its own floor.
    const legend_x = right + 12;
    w.draw_text("PUBLIC FLOOR", legend_x, @divTrunc(upper + middle, 2) - 4, 1, Color.hud_subtext);
    w.draw_text("WORKING FLOOR", legend_x, @divTrunc(middle + lower, 2) - 4, 1, Color.hud_subtext);
}

/// Hollin Keep's long gallery (P25-03): a wall band with the tapestry, door, trough, and
/// torch above a one-row floor whose cells show the grid's state.
fn render_gallery(w: *Canvas, frame: *const RenderFrame) void {
    const st = status_of(frame);
    const stone = Color{ .r = 52, .g = 48, .b = 46 };
    const mortar = Color{ .r = 34, .g = 31, .b = 30 };
    w.fill_rect(0, 0, w.width, w.height, Color{ .r = 14, .g = 12, .b = 14 });

    const origin = world_to_screen(0, 0, w.width, w.height);
    const far = world_to_screen(@as(i32, GALLERY_CELLS) * @as(i32, GALLERY_CELL_SIZE), @as(i32, GALLERY_CELL_SIZE), w.width, w.height);
    const cell_w = @divTrunc(far.x - origin.x, GALLERY_CELLS);
    const wall_top: i32 = 150;
    const wall_h = origin.y - wall_top;

    // Wall band with coursed stone.
    w.fill_rect(origin.x, wall_top, far.x - origin.x, wall_h, stone);
    var course = wall_top + 28;
    while (course < origin.y) : (course += 28) w.draw_line(origin.x, course, far.x, course, mortar);
    w.draw_text("HOLLIN KEEP - THE LONG GALLERY", origin.x + 12, wall_top - 40, 2, Color{ .r = 253, .g = 186, .b = 116 });
    w.draw_text("(THE ONLY WAY OUT IS BEHIND THE TAPESTRY)", origin.x + 12, wall_top - 18, 1, Color.hud_subtext);

    for (0..GALLERY_CELLS) |i| {
        const x = origin.x + @as(i32, @intCast(i)) * cell_w;
        const burning = gallery_has(st, i, .burning);
        const flammable = gallery_has(st, i, .flammable);
        const wet = gallery_has(st, i, .liquid);
        const rubble = gallery_has(st, i, .blocking);
        // Cells 2 to 5 are the tapestry's span; a span cell that is neither flammable nor
        // burning has been consumed.
        const in_span = i >= 2;
        const spent = in_span and !flammable and !burning;

        // Wall decoration above the cell.
        if (i == 0) {
            w.fill_rect(x + 24, origin.y - 70, cell_w - 48, 50, Color{ .r = 88, .g = 84, .b = 80 });
            w.fill_rect(x + 30, origin.y - 64, cell_w - 60, 20, Color{ .r = 37, .g = 99, .b = 155 });
        } else if (i == 1) {
            w.fill_rect(x + @divTrunc(cell_w, 2) - 4, wall_top + 60, 8, 40, Color{ .r = 70, .g = 60, .b = 50 });
            w.fill_circle(x + @divTrunc(cell_w, 2), wall_top + 52, 10, Color{ .r = 245, .g = 158, .b = 11 });
            w.fill_circle(x + @divTrunc(cell_w, 2), wall_top + 49, 5, Color{ .r = 254, .g = 240, .b = 138 });
        } else if (i == 5 and (st.gallery_door_revealed or spent or rubble)) {
            const door_col = if (rubble) Color{ .r = 30, .g = 26, .b = 24 } else Color{ .r = 101, .g = 67, .b = 33 };
            w.fill_rect(x + 30, wall_top + 40, cell_w - 60, wall_h - 40, door_col);
            w.draw_rect_outline(x + 30, wall_top + 40, cell_w - 60, wall_h - 40, Color{ .r = 60, .g = 40, .b = 20 });
        }
        if (in_span and flammable and !(i == 5 and st.gallery_door_revealed)) {
            w.fill_rect(x + 2, wall_top + 20, cell_w - 4, wall_h - 30, Color{ .r = 128, .g = 28, .b = 40 });
            w.draw_line(x + 10, wall_top + 60, x + cell_w - 10, wall_top + 60, Color{ .r = 202, .g = 138, .b = 4 });
        } else if (in_span and spent and i != 5) {
            w.fill_rect(x + 2, origin.y - 24, cell_w - 4, 18, Color{ .r = 28, .g = 22, .b = 20 });
        }
        if (burning) {
            var f: i32 = 0;
            while (f < 4) : (f += 1) {
                const fx = x + 18 + f * @divTrunc(cell_w - 36, 3);
                w.fill_circle(fx, origin.y - 40 - @mod(f * 17, 30), 16, Color{ .r = 234, .g = 88, .b = 12 });
                w.fill_circle(fx, origin.y - 34 - @mod(f * 17, 30), 8, Color{ .r = 253, .g = 224, .b = 71 });
            }
        }

        // Floor tile.
        const floor_col = if (rubble)
            Color{ .r = 40, .g = 36, .b = 34 }
        else if (burning)
            Color{ .r = 150, .g = 52, .b = 12 }
        else if (wet)
            Color{ .r = 32, .g = 74, .b = 120 }
        else if (flammable)
            Color{ .r = 150, .g = 128, .b = 62 }
        else if (spent)
            Color{ .r = 36, .g = 30, .b = 28 }
        else
            Color{ .r = 72, .g = 68, .b = 64 };
        w.fill_rect(x, origin.y, cell_w, far.y - origin.y, floor_col);
        w.draw_rect_outline(x, origin.y, cell_w, far.y - origin.y, mortar);
        if (rubble) {
            w.draw_line(x + 10, origin.y + 10, x + cell_w - 10, far.y - 10, Color{ .r = 90, .g = 84, .b = 80 });
            w.draw_line(x + cell_w - 10, origin.y + 10, x + 10, far.y - 10, Color{ .r = 90, .g = 84, .b = 80 });
        }
        if (gallery_has(st, i, .smoke)) {
            w.fill_rect(x, wall_top, cell_w, far.y - wall_top, Color{ .r = 140, .g = 140, .b = 150, .a = 90 });
        }
    }
}

fn entity_in_state(world: *const bespoke.World, entity_name: []const u8, state: []const u8) bool {
    const ent = world.lookup_entity(entity_name) orelse return false;
    const rel = world.lookup_relation(state) orelse return false;
    return world.has_fact(ent, rel, null);
}

/// The status hook every proof registers with its bridge: reads each proof's puzzle facts
/// by the names its script uses. Moved unchanged from the engine's `capture_frame`.
pub fn capture_status(world: *const bespoke.World, frame: *RenderFrame) void {
    const st = frame.host_status_mut(Status);
    capture_gallery(world, st);
    st.lane_lamp_lit = lit(world, "LaneLamp");
    st.steps_lamp_lit = lit(world, "StepsLamp");
    st.jackdaw_nesting = nesting(world);
    // 5. Query relational facts for status indicators
    st.cheese_holder = .none;
    st.charmed_target = .none;
    if (world.lookup_entity("Cheese")) |cheese_id| {
        if (world.lookup_relation("Carries")) |carries_rel| {
            if (world.find_first(null, carries_rel, @intFromEnum(cheese_id))) |f| {
                st.cheese_holder = f.subject;
            }
        }
    }
    if (world.lookup_relation("CharmedBy")) |charmed_rel| {
        if (world.find_first(null, charmed_rel, null)) |f| {
            st.charmed_target = f.subject;
        }
    }

    // 5b. Capture Spitting Contest facts (P10-03, D-012)
    st.spit_is_thick = false;
    if (world.lookup_relation("Thick")) |rel| {
        st.spit_is_thick = world.has_fact(null, rel, null);
    }
    st.pegs_tampered = false;
    if (world.lookup_relation("Tampered")) |rel| {
        st.pegs_tampered = world.has_fact(null, rel, null);
    }
    st.wind_blowing = false;
    if (world.lookup_relation("Blowing")) |rel| {
        st.wind_blowing = world.has_fact(null, rel, null);
    }
    st.judge_distracted = false;
    if (world.lookup_relation("Distracted")) |rel| {
        st.judge_distracted = world.has_fact(null, rel, null);
    }

    // The Borrowed Beard status flags (P14-02, P35-04)
    st.gap_taped = false;
    if (world.lookup_relation("Taped")) |rel| {
        st.gap_taped = world.has_fact(null, rel, null);
    }
    st.gap_has_fur = false;
    if (world.lookup_relation("GapHasFur")) |rel| {
        st.gap_has_fur = world.has_fact(null, rel, null);
    }
    st.dog_startled = false;
    if (world.lookup_relation("Startled")) |rel| {
        st.dog_startled = world.has_fact(null, rel, null);
    }
    st.dog_fur_collected = false;
    if (world.lookup_relation("Carries")) |c_rel| {
        if (world.lookup_entity("DogFur")) |ch_id| {
            st.dog_fur_collected = world.has_fact(null, c_rel, ch_id.to_int());
        }
    }
    st.tamsin_disguised = false;
    if (world.lookup_relation("Disguised")) |rel| {
        st.tamsin_disguised = world.has_fact(null, rel, null);
    }
    st.berth_taken = false;
    if (world.lookup_relation("HasBerthTicket")) |rel| {
        st.berth_taken = world.has_fact(null, rel, null);
    }

    // 5c. Capture Living Village drives & social graph relations (P18-01..P18-03, D-021)
    st.villager_drive_count = 0;
    st.social_edge_count = 0;
    st.village_crime_active = false;
    st.village_warrant_active = false;
    st.village_arrest_made = false;

    if (world.lookup_relation("Hunger")) |hunger_rel| {
        const energy_rel = world.lookup_relation("Energy");
        const gold_rel = world.lookup_relation("Gold");
        const act_rel = world.lookup_relation("Activity");
        const rumor_rel = world.lookup_relation("KnowsRumor");
        const wit_rel = world.lookup_relation("Witnessed");
        const arr_rel = world.lookup_relation("Arrested");
        const stolen_rel = world.lookup_relation("StolenFrom");
        const warrant_rel = world.lookup_relation("WarrantFor");

        if (stolen_rel) |sr| st.village_crime_active = world.has_fact(null, sr, null);
        if (warrant_rel) |wr| st.village_warrant_active = world.has_fact(null, wr, null);
        if (arr_rel) |ar| st.village_arrest_made = world.has_fact(null, ar, null);

        var vd_count: usize = 0;
        for (frame.entities[0..frame.entity_count]) |re| {
            if (vd_count >= st.villager_drives.len) break;
            if (world.get_property(re.entity, hunger_rel)) |h_val| {
                var vd = VillagerDrive{
                    .entity = re.entity,
                    .hunger = @intCast(@min(100, h_val)),
                    .energy = if (energy_rel) |er| @intCast(@min(100, world.get_property(re.entity, er) orelse 0)) else 0,
                    .gold = if (gold_rel) |gr| @intCast(@min(999, world.get_property(re.entity, gr) orelse 0)) else 0,
                    .activity = if (act_rel) |ar| @intCast(@min(20, world.get_property(re.entity, ar) orelse 0)) else 0,
                    .knows_rumor = if (rumor_rel) |rr| world.has_fact(re.entity, rr, null) else false,
                    .is_witness = if (wit_rel) |wr| world.has_fact(re.entity, wr, null) else false,
                    .is_arrested = if (arr_rel) |ar| world.has_fact(re.entity, ar, null) else false,
                };
                const n = re.get_name();
                const nlen = @min(n.len, vd.name.len);
                @memcpy(vd.name[0..nlen], n[0..nlen]);
                vd.name_len = @intCast(nlen);
                st.villager_drives[vd_count] = vd;
                vd_count += 1;
            }
        }
        st.villager_drive_count = vd_count;

        // Capture key social and emergence edges for the Social Graph HUD
        const edge_rels = [_]struct { name: []const u8, kind: u8 }{
            .{ .name = "Arrested", .kind = 4 },
            .{ .name = "WarrantFor", .kind = 3 },
            .{ .name = "KnowsRumor", .kind = 2 },
            .{ .name = "Grudge", .kind = 1 },
            .{ .name = "Friend", .kind = 0 },
        };
        var se_count: usize = 0;
        for (edge_rels) |er_info| {
            if (world.lookup_relation(er_info.name)) |rel_id| {
                var q_it = world.query(null, rel_id, null);
                while (q_it.next()) |f| {
                    if (se_count >= st.social_edges.len) break;
                    const s_name = world.get_entity_name(f.subject) orelse continue;
                    const o_name = world.get_entity_name(bespoke.EntityId.from_int(f.object_or_value)) orelse continue;
                    // Avoid duplicate undirected Friend lines
                    if (er_info.kind == 0 and f.subject.to_int() > f.object_or_value) continue;

                    var se = SocialEdge{ .kind = er_info.kind };
                    const slen = @min(s_name.len, se.from_name.len);
                    @memcpy(se.from_name[0..slen], s_name[0..slen]);
                    se.from_len = @intCast(slen);

                    const olen = @min(o_name.len, se.to_name.len);
                    @memcpy(se.to_name[0..olen], o_name[0..olen]);
                    se.to_len = @intCast(olen);

                    st.social_edges[se_count] = se;
                    se_count += 1;
                }
            }
        }
        st.social_edge_count = se_count;
    }

    // 5c-bell. Capture Bell Tower scenario state (P22-03). Looked up by entity, not just by
    // relation, because `lit` is a generic state other scripts may also use.
    st.bell_brazier_lit = entity_in_state(world, "Brazier", "Lit");
    st.bell_chain_loosed = entity_in_state(world, "IronChain", "Loosed");
    st.bell_ringing = entity_in_state(world, "GreatBell", "Ringing");
    st.bell_beacon_lit = entity_in_state(world, "Beacon", "Lit");
    st.bell_fork_taken = false;
    if (world.lookup_relation("Carries")) |carries| {
        if (world.lookup_entity("TuningFork")) |fork| {
            st.bell_fork_taken = world.has_fact(null, carries, fork.to_int());
        }
    }

    // 5d. Capture the Donkey of Lamp Point status flags (P20-01..P20-03, D-023, P35-05)
    st.donkey_tangled = false;
    if (world.lookup_relation("Tangled") orelse world.lookup_relation("TangledWith")) |rel| {
        st.donkey_tangled = world.has_fact(null, rel, null);
    }
    st.donkey_retreating = false;
    if (world.lookup_relation("DonkeyRetreating") orelse world.lookup_relation("Retreating")) |rel| {
        st.donkey_retreating = world.has_fact(null, rel, null);
    }
    st.tamsin_knocked_down = false;
    if (world.lookup_relation("KnockedDown") orelse world.lookup_relation("Knocked_down")) |rel| {
        st.tamsin_knocked_down = world.has_fact(null, rel, null);
    }
    st.anchor_moved = false;
    if (world.lookup_relation("AnchorMoved") orelse world.lookup_relation("Anchor_moved")) |rel| {
        st.anchor_moved = world.has_fact(null, rel, null);
    }

    // 5f. Capture Three Tides puzzle status flags (P21-03, D-025)
    st.tides_tree_felled = false;
    if (world.lookup_relation("TreeFelled")) |rel| {
        st.tides_tree_felled = world.has_fact(null, rel, null);
    }
    st.tides_port_aged = false;
    if (world.lookup_relation("PortAgedIntoVinegar")) |rel| {
        st.tides_port_aged = world.has_fact(null, rel, null);
    }
    st.tides_well_charged = false;
    if (world.lookup_relation("WellPowered")) |rel| {
        st.tides_well_charged = world.has_fact(null, rel, null);
    }
    st.tides_banner_sewn = false;
    if (world.lookup_relation("BannerSewn")) |rel| {
        st.tides_banner_sewn = world.has_fact(null, rel, null);
    }
    st.tides_juno_freed = false;
    if (world.lookup_relation("FreedFromTree")) |rel| {
        st.tides_juno_freed = world.has_fact(null, rel, null);
    }
    st.tides_juno_disguised = false;
    if (world.lookup_relation("GullDisguiseActive")) |rel| {
        st.tides_juno_disguised = world.has_fact(null, rel, null);
    }
    st.tides_puzzle_solved = false;
    if (world.lookup_relation("TidesSolved")) |rel| {
        st.tides_puzzle_solved = world.has_fact(null, rel, null);
    }

    // 5g. The Copper Weathercock's flags (P31-01..P31-03, D-027, P35-07)
    st.weathercock_flooded = false;
    if (world.lookup_relation("CustomsFlooded")) |rel| {
        st.weathercock_flooded = world.has_fact(null, rel, null);
    }
    st.weathercock_note_delivered = false;
    if (world.lookup_relation("NoteDelivered")) |rel| {
        st.weathercock_note_delivered = world.has_fact(null, rel, null);
    }
    st.keystone_converged = false;
    if (world.lookup_relation("KeystoneAtConvergence")) |rel| {
        st.keystone_converged = world.has_fact(null, rel, null);
    }
    st.keystone_returned = false;
    if (world.lookup_relation("KeystoneMaterialized")) |rel| {
        st.keystone_returned = world.has_fact(null, rel, null);
    }
    st.weathercock_solved = false;
    if (world.lookup_relation("WeathercockSolved")) |rel| {
        st.weathercock_solved = world.has_fact(null, rel, null);
    }

    // Long Gallery (P44-06)
    st.long_gallery_pell_found = entity_in_state(world, "Pell", "Found");

    // Word Foundry (P44-04)
    st.foundry_known_mask = 0;
    st.foundry_glowing = entity_in_state(world, "Crucible", "Glowing");
    st.foundry_tempered = entity_in_state(world, "Crucible", "Tempered");
    if (world.lookup_entity("Maren")) |maren| {
        if (world.lookup_relation("Knows")) |knows| {
            const lex_words = [_][]const u8{ "Spark", "Forge", "Ember", "Water", "Bolt", "Ward" };
            for (lex_words, 0..) |wname, i| {
                if (world.lookup_entity(wname)) |we| {
                    if (world.has_fact(maren, knows, we.to_int())) {
                        st.foundry_known_mask |= (@as(u8, 1) << @as(u3, @intCast(i)));
                    }
                }
            }
        }
    }

    // Cinder Table (P44-05)
    st.cinder_hands = .{ 0, 0, 0 };
    st.cinder_played = @as([12]u8, @splat(0));
    st.cinder_played_count = 0;
    st.cinder_turn = 0;
    st.cinder_suit_led = 0;
    st.cinder_ossic_void = false;
    if (world.lookup_entity("TheCinderTable") != null) {
        const card_names = [_][]const u8{
            "SaltOne", "SaltTwo", "SaltThree", "SaltFour",
            "ReedOne", "ReedTwo", "ReedThree", "ReedFour",
            "CinderOne", "CinderTwo", "CinderThree", "CinderFour",
        };
        const seat_cards = [3][4]u8{
            .{ 1, 9, 10, 2 },
            .{ 3, 5, 6, 7 },
            .{ 4, 11, 12, 8 },
        };
        const seat_names = [3][]const u8{ "Maren", "Ossic", "Ines" };
        if (world.lookup_relation("Knows")) |knows| {
            for (seat_names, 0..) |sname, s_idx| {
                if (world.lookup_entity(sname)) |se| {
                    for (seat_cards[s_idx], 0..) |code, c_idx| {
                        if (world.lookup_entity(card_names[code - 1])) |ce| {
                            if (world.has_fact(se, knows, ce.to_int())) {
                                st.cinder_hands[s_idx] |= (@as(u8, 1) << @as(u3, @intCast(c_idx)));
                            }
                        }
                    }
                }
            }
        }
        if (world.lookup_relation("Played")) |played| {
            const sl = world.facts.slice();
            const rels = sl.items(.relation);
            const objs = sl.items(.object_or_value);
            for (0..world.facts.len) |i| {
                if (rels[i] != played or st.cinder_played_count >= 12) continue;
                for (card_names, 1..) |cname, code| {
                    if (world.lookup_entity(cname)) |ce| {
                        if (objs[i] == ce.to_int()) {
                            st.cinder_played[st.cinder_played_count] = @intCast(code);
                            st.cinder_played_count += 1;
                            break;
                        }
                    }
                }
            }
        }
        if (world.lookup_relation("Turn")) |turn| {
            for (seat_names, 1..) |sname, sid| {
                if (world.lookup_entity(sname)) |se| {
                    if (world.has_fact(se, turn, null)) st.cinder_turn = @intCast(sid);
                }
            }
        }
        if (world.lookup_relation("SuitLed")) |led| {
            if (world.lookup_entity("Salt")) |s| if (world.has_fact(s, led, null)) {
                st.cinder_suit_led = 1;
            };
            if (world.lookup_entity("Reed")) |r_ent| if (world.has_fact(r_ent, led, null)) {
                st.cinder_suit_led = 2;
            };
            if (world.lookup_entity("Cinder")) |c| if (world.has_fact(c, led, null)) {
                st.cinder_suit_led = 3;
            };
        }
        if (world.lookup_entity("Ossic")) |ossic| {
            if (world.lookup_entity("Cinder")) |cinder| {
                if (world.lookup_relation("Void")) |v_rel| {
                    st.cinder_ossic_void = world.has_fact(ossic, v_rel, cinder.to_int());
                }
            }
        }
    }
}

fn hud(w: *Canvas, frame: *const RenderFrame) void {
    // 6-branch. Branch-world collapse countdown HUD (P31-01, P31-02, D-027)
    if (status_of(frame).branch_active) {
        const count_str = status_of(frame).countdown();
        const bw: i32 = 360;
        const bh: i32 = 34;
        const party_right_w: i32 = if (frame.party_count > 1)
            @as(i32, @intCast(frame.party_count)) * (88 + 8) + 10
        else
            0;
        const bx = w.width - bw - 20 - party_right_w;
        const by: i32 = 7;

        w.fill_rect(bx, by, bw, bh, Color{ .r = 25, .g = 15, .b = 40, .a = 235 });
        w.draw_rect_outline(bx, by, bw, bh, Color.countdown_warn);
        w.draw_rect_outline(bx + 1, by + 1, bw - 2, bh - 2, Color.vortex_purple);

        var t_buf: [64]u8 = undefined;
        const t_text = std.fmt.bufPrint(&t_buf, "MONTH ENDS IN: {s}", .{count_str}) catch "MONTH ENDS";
        w.draw_text(t_text, bx + 12, by + 9, 2, Color{ .r = 254, .g = 202, .b = 202 });
    }
}

fn overlay(w: *Canvas, frame: *const RenderFrame) void {
    // 12b. Branch expiry fail-state modal (P31-01, D-027)
    if (status_of(frame).branch_collapsed) {
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 0, .g = 0, .b = 0, .a = 230 });
        const mw: i32 = 640;
        const mh: i32 = 120;
        const mx = @divTrunc(w.width - mw, 2);
        const my = @divTrunc(w.height - mh, 2);
        w.fill_rect(mx, my, mw, mh, Color{ .r = 15, .g = 8, .b = 20, .a = 250 });
        w.draw_rect_outline(mx, my, mw, mh, Color.countdown_warn);
        w.draw_rect_outline(mx + 2, my + 2, mw - 4, mh - 4, Color.vortex_purple);
        w.draw_text("THE BORROWED MONTH TEARS AWAY", mx + 36, my + 24, 2, Color.countdown_warn);
        w.draw_text("The branch expired before the loop closed. Rewind [R] required.", mx + 24, my + 66, 1, Color{ .r = 224, .g = 242, .b = 254 });
    }
}

// ---------------------------------------------------------------------------
// Save thumbnails (P32-03d, D-041): the proofs' 16x12 save-slot palettes
// ---------------------------------------------------------------------------

const save = bespoke.save;

pub const thumbnails = save.ThumbnailPainter{
    .backdrop = thumbnail_backdrop,
    .actor = thumbnail_actor,
};

/// Moved unchanged from the engine's `generate_thumbnail`. Scenes it does not recognise,
/// including a save with no scene, get the tavern's hearth.
fn thumbnail_backdrop(scene_name: []const u8, x: usize, y: usize) ?u8 {
    const has = struct {
        fn f(name: []const u8, part: []const u8) bool {
            return std.mem.indexOf(u8, name, part) != null;
        }
    }.f;
    const rgb = save.pack_rgb332;
    if (has(scene_name, "Spit") or has(scene_name, "Pip")) {
        if (y < 4) return rgb(25, 45, 95); // Dusk sky
        if (y < 7) return rgb(20, 90, 150); // Ocean
        return if (x < 10) rgb(45, 110, 55) else rgb(190, 170, 110); // Grass & beach
    } else if (has(scene_name, "Net Loft") or has(scene_name, "Garden") or has(scene_name, "Courtyard")) {
        if (y < 4) return rgb(135, 185, 230); // Harbour sky
        if (y < 7) return rgb(160, 110, 60); // Fence & stone
        return rgb(55, 125, 50); // Yard grass
    } else if (has(scene_name, "Harbour Office") or has(scene_name, "Shop")) {
        return if (y < 6) rgb(85, 75, 65) else rgb(150, 95, 45); // Office wall, floor & counter
    } else if (has(scene_name, "Inn Landing") or has(scene_name, "Corridor")) {
        return if (y < 6) rgb(110, 30, 40) else rgb(55, 25, 20); // Landing walls, wainscot
    } else if (has(scene_name, "Cellar")) {
        return if (y < 6) rgb(25, 35, 55) else rgb(40, 50, 70); // Cellar wall, stone floor
    } else if (has(scene_name, "Tidewalk")) {
        return if (y < 5) rgb(15, 30, 70) else rgb(40, 75, 50); // Night sky, harbour walk
    } else if (has(scene_name, "Fencing Yard")) {
        return if (y < 5) rgb(70, 20, 35) else rgb(45, 35, 45); // Yard wall, duel circle
    }
    // Tavern warm hearth & timber
    if (x >= 1 and x <= 3 and y >= 3 and y <= 5) return rgb(245, 140, 30); // Hearth fire glow
    return if (y < 6) rgb(55, 38, 28) else rgb(80, 52, 34);
}

fn thumbnail_actor(name: []const u8) ?u8 {
    const is = struct {
        fn f(a: []const u8, b: []const u8) bool {
            return std.mem.eql(u8, a, b);
        }
    }.f;
    if (is(name, "Guard") or is(name, "Tamsin") or is(name, "CaptainRook")) return save.pack_rgb332(50, 130, 245); // Blue
    if (is(name, "Cat")) return save.pack_rgb332(240, 120, 30); // Orange / Tan
    if (is(name, "Bard") or is(name, "Vell")) return save.pack_rgb332(180, 70, 240); // Purple
    return null;
}
