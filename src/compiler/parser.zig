const std = @import("std");
const lexer_mod = @import("lexer.zig");
pub const Lexer = lexer_mod.Lexer;
pub const Token = lexer_mod.Token;
pub const TokenTag = lexer_mod.TokenTag;
const draft_mod = @import("../draft.zig");
const grid_mod = @import("../grid.zig");
const walk_area_mod = @import("../walk_area.zig");
const agency_mod = @import("../agency.zig");
const decision_mod = @import("../decision.zig");
const dilemma_mod = @import("../dilemma.zig");
const hint_mod = @import("../hint.zig");
const value_mod = @import("../value.zig");
const limits_mod = @import("../limits.zig");
const spell_mod = @import("../spell.zig");
const text_limits = @import("../text_limits.zig");
const command_mod = @import("../command.zig");
const duel_mod = @import("../duel.zig");
const phrase_mod = @import("../phrase.zig");
const mml = @import("../mml.zig");
const camera_mod = @import("../camera.zig");
const shake_mod = @import("../shake.zig");
const image_mod = @import("../image.zig");
const height_mod = @import("../height.zig");
const png_mod = @import("../png.zig");

/// Whether a build may read `image X from "<file>.png"` (D-151, D-193). Native builds may: the
/// command line compiles art. A freestanding build is a game's browser runtime, which never
/// decodes PNG, unless its root declares `pub const bespoke_reads_image_files = true`; only the
/// Studio's module does, because it is an authoring tool that checks a project as the command
/// line would. A separate function so the rule has a native test.
pub fn reads_image_files(comptime os: std.Target.Os.Tag, comptime root_opts_in: bool) bool {
    return os != .freestanding or root_opts_in;
}

fn root_reads_image_files() bool {
    const root = @import("root");
    return @hasDecl(root, "bespoke_reads_image_files") and root.bespoke_reads_image_files;
}
const art_import = @import("../art_import.zig");

/// Reads a file a script names, such as `image X from "lamp.png"` (P46-04, D-156). Only the
/// command line supplies one; the browser and `check_source` compile with none, so a script
/// that names a file there gets a diagnostic rather than a silent gap.
pub const FileSource = struct {
    context: *anyopaque,
    read: *const fn (context: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]const u8,
};
const diagnostic_mod = @import("diagnostic.zig");
const Suggestions = diagnostic_mod.Suggestions;
pub const Note = draft_mod.Note;
pub const Notes = draft_mod.Notes;

/// A fade's what, target, and beats, as `fade music` and a score's `fade` line write them.
/// A camera order (P64-02, D-308): what, the mark or actor it names, and a pan's ticks.
pub const CameraOrder = struct {
    order: camera_mod.Order,
    target: []const u8,
    ticks: u32 = 1,
};

pub const MusicFade = struct {
    param: mml.FadeParam,
    target: i32,
    beats: u8 = mml.DEFAULT_LAYER_FADE,
};

/// The most `or` branches a `when` rule or `where` guard may have (P73-11, D-349); the package
/// format's `MAX_OR_GROUPS` matches it.
pub const MAX_OR_BRANCHES: usize = 8;

pub const FactPattern = struct {
    relation: []const u8,
    args: []const []const u8, // e.g. ["Holder", "Item"] or ["victim", "_"]
    /// `!Lit(room)` or `not Lit(room)` in a cue guard or `when` rule: the clause holds when no
    /// fact matches (D-271). A choice's `where` does not take it.
    negated: bool = false,
    /// The `or` branch the pattern is in (P73-11, D-349); 0 for a plain conjunction.
    group: u8 = 0,
};

/// The ordering operators of a number comparison (P73-12, D-350).
pub const CompareOp = enum { gte, gt, lte, lt };

pub const Expr = union(enum) {
    roll_gte: struct { count: u8, sides: u8, threshold: u32 },
    /// `Gold(Hero) >= 3` (P73-12, D-350): the value of a property relation compared with a
    /// whole number. False when the subject has no value. `value` is the number as written
    /// (`-3` on an axis); codegen encodes it.
    /// `right` (P74-08, D-359): another property's value, `Rep(A) >= Mask(A)`; `value` is then
    /// empty.
    compare: struct { pattern: FactPattern, op: CompareOp, value: []const u8, right: ?FactPattern = null },
    not_fact: FactPattern,
    has_fact: FactPattern,
    /// `2 of Clue(_)`: at least `threshold` facts match the pattern (P44-02).
    count_at_least: struct { pattern: FactPattern, threshold: u32 },
    /// `6 points of Clue(_)`: the matched facts' third slots total at least `threshold`.
    points_at_least: struct { pattern: FactPattern, threshold: u32 },
    /// `A is near B` (P50-16, D-229): on the same mark, or on marks a walkway joins.
    near: struct { a: []const u8, b: []const u8, negated: bool = false },
    /// `A and B and ...` (P73-01, D-335): holds when every part holds. Parts are read left to
    /// right and reading stops at the first that fails, so a `roll` after it draws no dice.
    all_of: []const Expr,
    /// `A or B or ...` (P73-01, D-335): holds when any part holds, read left to right until
    /// one does.
    any_of: []const Expr,
    /// `not (...)` (P73-01, D-335): a parenthesised condition, negated. `not Fact(...)` stays
    /// `not_fact`.
    not_group: *const Expr,
};

pub const MoverKind = enum { wander, follow, chase, stop };

pub const Stmt = union(enum) {
    /// `hands off` (true) or `hands on` (false) (P59-04, D-274): locks the player's input for
    /// a scripted beat, and gives it back.
    hands: bool,
    /// `game over "text"` (P59-05, D-275): says the text, ends play, and ends the routine.
    game_over: []const u8,
    /// `wander <Actor>`, `follow <Actor> after <Target>`, `chase <Actor> after <Target>`, and
    /// `stop <Actor>` (P60-01, D-278): set or clear the actor's mover and carry on at once.
    mover: struct {
        kind: MoverKind,
        entity: []const u8,
        target: []const u8 = "",
        line: u32 = 0,
        col: u32 = 0,
    },
    remember: struct {
        relation: []const u8,
        args: []const []const u8,
        ttl_ticks: u32,
        /// The `remember` line, in the expanded text, for a fact's writer (P47-09, D-205).
        line: u32 = 0,
    },
    forget: struct {
        relation: []const u8,
        args: []const []const u8,
    },
    /// `forget everything about <Subject>` (P74-22, D-371).
    forget_subject: struct {
        subject: []const u8,
        line: u32,
        col: u32,
    },
    /// `raise Rel(S) by A [scaled by X / N]` and `lower ...` (P74-07, D-358).
    adjust: struct {
        target: FactPattern,
        lower: bool,
        amount: NumberTerm,
        scale: ?NumberTerm = null,
        divisor: u32 = 1,
        line: u32,
        col: u32,
    },
    /// `roll NdM into Rel(S)` or `roll A to B into Rel(S)` (P74-07, D-358). `low` and `high`
    /// are the literal texts of the second form; empty for dice.
    roll_into: struct {
        target: FactPattern,
        count: u8 = 0,
        sides: u8 = 0,
        low: []const u8 = "",
        high: []const u8 = "",
        line: u32,
        col: u32,
    },
    /// `pick v where Rel(...) [weighted by W(v)] into Rel(S)` (P74-21, D-370): one match of
    /// the pattern, drawn from the run's dice, into a property.
    pick_into: struct {
        variable: []const u8,
        pattern: FactPattern,
        /// The pattern's other argument when it reads a property, as in
        /// `Unseen(Current(Player), e)`; that argument's text is the read's relation.
        read: ?FactPattern = null,
        weight: ?FactPattern = null,
        target: FactPattern,
        line: u32,
        col: u32,
    },
    /// `ask Player "prompt" into Rel` or `into Rel(S)` (P74-10, D-362): the next typed line
    /// answers, stored as an entity named `#text:<answer>`. `into Rel` stores on the entity
    /// asked, so `target.args` always holds the subject.
    /// `prompt "Body"` or `prompt "Heading": "Body"` on the line before a choice set (P74-18,
    /// D-367). The parser places it directly before the set's `choice_block`.
    choice_prompt: struct {
        heading: ?[]const u8 = null,
        body: []const u8,
        line: u32,
    },
    ask: struct {
        asked: []const u8,
        prompt: []const u8,
        target: FactPattern,
        line: u32,
        col: u32,
    },
    /// `watch <Scene>`, or `stop watching` when null (P50-19, D-228): the room the player
    /// watches from where they stand.
    watch_scene: ?[]const u8,
    /// `open branch <Name>` (P50-13, D-235): opens a declared branch world as the tick ends.
    open_branch: struct { name: []const u8, line: u32, col: u32 },
    /// `place <Thing> at <Scene> <Mark>` (P50-13, D-235): sets a person or prop on a mark at
    /// once, with no walk.
    place_thing: struct { thing: []const u8, scene: []const u8, mark: []const u8, line: u32, col: u32 },
    /// `duel <Player> with <Foe>` (P50-11, D-226): starts the script's duel.
    start_duel: struct { player: []const u8, foe: []const u8, line: u32, col: u32 },
    /// `choose path <Name>` (P50-27, D-225): selects a stageplay path, as a host's
    /// `select_path` does.
    choose_path: struct { name: []const u8, line: u32, col: u32 },
    /// `start <Routine>` (P50-27, D-225): runs a declared routine for the actor its declaration
    /// names, unless it is already running.
    start_routine: struct { name: []const u8, line: u32, col: u32 },
    /// `fire <Cue>(<Actor>[, <Target>[, <Target>]])` (P50-26, D-223): fires a cue, whose
    /// handler runs on the next tick, as a typed command's or a click's does.
    fire: struct {
        cue: []const u8,
        args: []const []const u8,
        line: u32,
        col: u32,
    },
    pour: struct { source: []const u8, target: []const u8 },
    /// `act <Cue>(<Actor>, <Target>[, <Target>])` (P64-05, D-311): walks the actor to the
    /// target as a click does, unless the cue is `LooksAt`, then fires the cue and waits for its
    /// tick; a walk that ends elsewhere drops it.
    act: struct {
        cue: []const u8,
        args: []const []const u8,
        line: u32,
        col: u32,
    },
    walk: struct {
        entity: []const u8,
        target: []const u8,
        /// `walk <Actor> to <Scene> at <Mark>` (D-218): the scene's mark the actor goes to. An
        /// unquoted name keeps `at Mark` in `target`; codegen splits it as for `transition`.
        mark: ?[]const u8 = null,
        /// The statement's line, for an unknown mark.
        line: u32 = 0,
        col: u32 = 0,
    },
    /// `walk <Actor> through <exit mark> [to <Mark>]` (P73-06, D-342): to the door a room declares
    /// with `exit`, a pause there, out at the door's far mark, and on to the mark if named.
    walk_through: struct {
        entity: []const u8,
        door: []const u8,
        then: ?[]const u8 = null,
        line: u32 = 0,
        col: u32 = 0,
    },
    face: struct {
        entity: []const u8,
        target: []const u8,
    },
    wait_ticks: struct { ticks: u32, line: u32 = 0 },
    wait_until: Expr,
    loop_stmt: []const Stmt,
    if_stmt: struct {
        cond: Expr,
        body: []const Stmt,
        /// The `else:` block, run when the condition fails (D-271); empty when there is none.
        /// An `else if` is this block holding one `if` (D-336).
        else_body: []const Stmt = &.{},
        /// The `if` keyword in the source, so a warning can point at the statement (D-336).
        at: []const u8 = "",
    },
    interrupt_with: struct {
        entity: []const u8,
        body: []const Stmt,
    },
    say: struct {
        speaker: []const u8,
        text: []const u8,
        /// A line of a dialogue, which `hearing: room` never hides (D-343).
        dialogue: bool = false,
        /// The `say` line, in the expanded text, for the dialogue map (P47-04, D-204).
        line: u32 = 0,
    },
    animate: struct {
        target: []const u8,
        clip: []const u8,
        is_stop: bool = false,
        line: u32 = 0,
    },
    transition_scene: struct {
        target_scene: []const u8,
        /// `transition to scene X at Mark` (P50-14, D-214): where the player arrives. An
        /// unquoted name keeps `at Mark` in `target_scene`; codegen splits it when the whole
        /// text is not a scene, so a scene named with "at" still works.
        mark: ?[]const u8 = null,
        /// The statement's line, for an unknown mark (an unquoted name is not a source slice).
        line: u32 = 0,
        col: u32 = 0,
    },
    choice_block: []const DialogueChoice,
    resume_stmt: void,
    /// A bare `stop`: ends the routine or handler running it, here (D-271).
    stop_routine: void,
    /// `weave <Draft> on <Target>`: caster is the executing fiber's owner (P22-01, D-029).
    weave: struct {
        draft: []const u8,
        target: []const u8,
    },
    /// `echo <Draft>` (P69-02, D-328): queues a declared draft's motif for world audio playback.
    echo_draft: []const u8,
    /// `echo(n1, n2, n3, n4)` or `echo n1, n2, n3, n4` (P69-02, D-328): queues literal notes.
    echo_notes: Notes,
    /// `play score <Name>`, or `stop score` when null (P28-03, D-062).
    play_score: ?[]const u8,
    /// `fade music <what> to <N> [over <beats>]` (P63-06, D-305).
    music_fade: MusicFade,
    /// `pan camera to <Mark> [over <N> ticks]`, `camera at <Mark>`, or `camera follows <Actor>`
    /// (P64-02, D-308).
    camera: CameraOrder,
    /// `shake screen for <N> ticks [strength <S>]` (P64-04, D-310): ticks, then strength.
    shake: struct { ticks: u32, strength: u32, line: u32 = 0 },
    /// `talk <Dialogue>` (P47-15, D-206): replaced by the dialogue's lines once the script is
    /// read (`expand_talks`), so code generation never meets one.
    talk: struct { name: []const u8, line: u32, args: []const []const u8 = &.{} },
    /// Opens a parameterised dialogue's lines, which `expand_talks` brackets with `unbind`
    /// (P73-06, D-344): inside, each parameter stands for the value `talk` gave it.
    bind: struct { params: []const []const u8, args: []const []const u8 },
    unbind: void,
};

/// `dialogue <Name>:` (P47-15, D-206): a conversation of dialogue lines that `talk` runs where
/// it stands. `body` is as written; `talk` lines in it are expanded like any other body's.
pub const DialogueDecl = struct {
    name: []const u8,
    /// `dialogue Name(who, what):` (P73-06, D-344): lowercase names `talk` gives values to.
    params: []const []const u8 = &.{},
    speaker: []const u8,
    line: u32,
    end_line: u32,
    body: []const Stmt,
};

/// `draft <Name>(n1, n2, n3, n4) [reverse <Inverse>]` or
/// `draft <Name> random [palindrome] [up to <Note>] [needs <Note>...] [reverse <Inverse>]` (P22-01, P69-03).
pub const DraftDecl = struct {
    name: []const u8,
    notes: Notes,
    reverse_name: ?[]const u8 = null,
    is_random: bool = false,
    rule: draft_mod.RandomRule = .{},
    line: u32 = 0,
    col: u32 = 0,
};

/// Source position of a `weave` statement, kept so undeclared drafts report where they were used.
/// A `choose path` or `start` statement, checked against the declarations once the whole
/// script is read (D-225).
const RunRef = struct {
    kind: enum { path, routine, duel, scene, branch },
    name: []const u8,
    line: u32,
    column: u32,
};

const WeaveRef = struct {
    kind: enum { weave, echo } = .weave,
    draft: []const u8,
    line: u32,
    column: u32,
};

pub const DialogueChoice = struct {
    text: []const u8,
    guard: ?Expr = null,
    where_patterns: []const FactPattern = &[_]FactPattern{},
    /// `from <n>` after a `where` that binds a variable: matches to skip (P74-20, D-369).
    from: ?NumberTerm = null,
    /// `take <n>` after such a `where`: the most matches offered, 1 to 9 (P74-20, D-369).
    take: ?u8 = null,
    body: []const Stmt,
    /// The `choice` line, in the expanded text, for the dialogue map (P47-04, D-204).
    line: u32 = 0,
};

pub const Routine = struct {
    name: []const u8,
    entity: []const u8,
    body: []const Stmt,
    /// Where the name begins, so a semantic error can point at the declaration.
    line: u32 = 0,
    column: u32 = 0,
};

pub const CueHandler = struct {
    cue_name: []const u8,
    params: []const []const u8,
    where_patterns: []const FactPattern,
    body: []const Stmt,
    /// The handler's first line, in the expanded text (P47-05, D-202).
    line: u32 = 0,
};

pub const WhenEdge = enum {
    rising, // when Condition:
    falling, // when X stops State:
    on_expire, // when Entity forgets Relation:
    on_arrive, // when Actor arrives at Mark:
};

/// Relation naming the single trigger pattern of an arrival rule: `ArrivesAt(Actor, Mark)`.
/// It is never asserted as a fact; codegen resolves the mark to a waypoint id (P32-18, D-036).
pub const ARRIVES_RELATION = "ArrivesAt";

/// The speaker of a narrated line (D-340): the stage, which hosts show without a name.
pub const STAGE_SPEAKER = "Scene";
const OLD_SAY_SCENE = "BeSpoke 2.0 removed 'say Scene:'; write 'narrate \"...\"'";
const OLD_COMMA = "BeSpoke 2.0 removed the comma between facts; write 'and'";
const OLD_TRANSITION_COLON = "BeSpoke 2.0 removed the colon after 'transition to scene'; write 'transition to scene Name'";

pub const WhenRule = struct {
    edge: WhenEdge = .rising,
    trigger_patterns: []const FactPattern,
    body: []const Stmt,
    /// `when each` (P48-16, D-170, D-186): once per matching row, with the row bound.
    each: bool = false,
};

/// A whole number or a property's value, as `raise` and `lower` take (P74-07, D-358).
pub const NumberTerm = union(enum) {
    literal: []const u8,
    fact: FactPattern,
};

pub const RelationDecl = struct {
    name: []const u8,
    is_property: bool,
    /// The parameters the declaration lists; 0 when it lists none or the relation is a state
    /// word. A use with more arguments is refused (P74-01).
    arity: u8 = 0,
    /// `property Rel(subject, value) from A to B` (P74-06, D-357): the declared range.
    range: ?ValueRange = null,
    /// `kept relation` or `kept property` (P74-09, D-360): its facts never roll back.
    kept: bool = false,
    line: u32 = 0,
};

/// The longest `profile` key (P74-09, D-360).
pub const MAX_PROFILE_KEY = 32;

/// A property's declared range, in the bounds `World.range_relation` takes.
pub const ValueRange = struct { min: i64, max: i64 };

/// A fact pattern as written, kept until every declaration is read, since a relation may be
/// declared after its first use (P74-01).
const FactUse = struct { relation: []const u8, count: usize, at: Token, third: ?Token = null, cue: bool = false };

/// One line of a `room <Scene>:` block (P47-11, D-199). Positions are art pixels as written;
/// codegen snaps them to world units.
pub const RoomPlace = struct { name: []const u8, x: u32, y: u32, prop: bool, at: Token };
pub const RoomWalkway = struct { a: []const u8, b: []const u8, at: Token };
pub const RoomExit = struct { mark: []const u8, to_scene: []const u8, to_mark: []const u8, at: Token };
/// `behind <r> <g> <b> at <y>`, `trigger <r> <g> <b>: <Prop>`, or `no-go <r> <g> <b>` (P60-02,
/// D-279): what one colour of the scene's layer image means.
pub const RoomLayerRule = struct { kind: image_mod.LayerKind, colour: image_mod.Colour, y: u16 = 0, prop: []const u8 = "", at: Token };
/// `scale <percent> at <y> to <percent> at <y>` (P60-03, D-280): people's size by where their
/// feet stand, `far` the end higher on the art.
pub const RoomScale = struct { far_y: u16, far_pct: u16, near_y: u16, near_pct: u16, at: Token };
/// `walk area [<Name>:] <x> <y>, <x> <y>, ... [facing <Direction>] [scale ...] [height <N>]`
/// (P60-05, D-282; P62-03, D-297; P64-03, D-309): one floor polygon, corners in art pixels, with
/// an optional name a fact shuts it by, a facing, a scale, and a height people stand at in it.
pub const RoomWalkArea = struct { points: []const image_mod.ArtPoint, name: []const u8 = "", facing: ?image_mod.Direction = null, scale: ?RoomScale = null, height: i16 = 0, at: Token };
/// `walk to <Prop> at <x> <y> [facing <Direction>]` (P62-02, D-295): where a walk to a prop ends.
pub const RoomWalkTo = struct { prop: []const u8, point: image_mod.ArtPoint, facing: ?image_mod.Direction, at: Token };
/// `start <Actor> at <Mark>` (P50-07, D-215): the mark a cast member starts on.
pub const RoomStart = struct { actor: []const u8, mark: []const u8, at: Token };
/// `speed <Actor> <N>` (P50-07, D-215): an actor's walking speed.
pub const SpeedDecl = struct { actor: []const u8, speed: u32, line: u32 };
/// The cues the host fires when the stage changes scene (D-216): `on enter <Scene>:` and
/// `on leave <Scene>:` handle them, and `on cue EntersScene(<Scene>):` is the same handler.
pub const SCENE_ENTER_CUE = "EntersScene";
pub const SCENE_LEAVE_CUE = "LeavesScene";

/// The fastest walking speed a script may give (D-215); the standard cast speed is 10.
pub const MAX_SPEED: u32 = 100;
/// The most party members a script may list: the portraits and number keys the window has.
pub const MAX_PARTY: usize = 4;
/// The most rooms one `region` line lists (P59-03, D-273).
pub const MAX_REGION_ROOMS: usize = 64;
/// `room <Scene>:`: where the scene's marks and props stand, which marks walkways join, and
/// where exits lead. Checked against the scene's lists before codegen sees it.
pub const RoomDecl = struct {
    scene: []const u8,
    at: Token,
    /// The block's last line, in the expanded text; a tool that rewrites the block replaces
    /// lines `at.line` to `end_line` (D-200).
    end_line: u32 = 0,
    places: []const RoomPlace,
    walkways: []const RoomWalkway,
    starts: []const RoomStart = &.{},
    exits: []const RoomExit,
    /// The layer colour lines (D-279), checked against the scene's `layers:` image.
    layer_rules: []const RoomLayerRule = &.{},
    /// The `scale` line (D-280), if any.
    scale: ?RoomScale = null,
    /// The `walk area` lines (D-282), in the order written.
    walk_areas: []const RoomWalkArea = &.{},
    /// The `walk to` lines (D-295), in the order written.
    walk_tos: []const RoomWalkTo = &.{},
};

/// A `status:` line (P74-19, D-368): its template as written, or null for `status: none`.
pub const StatusDecl = struct {
    text: ?[]const u8,
    line: u32,
};

pub const SceneDef = struct {
    name: []const u8,
    cast: std.array_list.Managed([]const u8),
    props: std.array_list.Managed([]const u8),
    marks: std.array_list.Managed([]const u8),
    /// `backdrop: <Image>` (P46-03): the image's name as written, resolved after parsing.
    backdrop: ?Token = null,
    /// `layers: <Image>` (P60-02, D-279): the layer image's name as written.
    layers: ?Token = null,
    /// `status: "..."` or `status: none` indented under the scene (P74-19, D-368).
    status: ?StatusDecl = null,
    /// The `scene` line and the last line of its `cast:`, `props:`, `marks:`, and `backdrop:`
    /// lines, in the expanded text; the room editor adds a first room block after `end_line`
    /// (D-200).
    line: u32 = 0,
    end_line: u32 = 0,

    pub fn init(allocator: std.mem.Allocator, name: []const u8) SceneDef {
        return .{
            .name = name,
            .cast = std.array_list.Managed([]const u8).init(allocator),
            .props = std.array_list.Managed([]const u8).init(allocator),
            .marks = std.array_list.Managed([]const u8).init(allocator),
        };
    }

    pub fn deinit(self: *SceneDef) void {
        self.cast.deinit();
        self.props.deinit();
        self.marks.deinit();
    }
};

pub const SocietyNeedDecl = struct {
    name: []const u8,
    worse: []const u8,
    max: u32,
    rate: u32,
    resting_rate: u32,
    seek: u32,
    satisfy: union(enum) {
        trade: struct {
            provider: ?[]const u8,
            price: u32,
            relief: u32,
            floor: u32,
            critical: ?u32,
            theft_relief: u32,
            theft_floor: u32,
            item: []const u8,
        },
        stay: struct {
            at: []const u8,
            restore: u32,
            until: u32,
            activity: []const u8,
            unaware: bool,
            state: []const u8,
            verb: []const u8,
        },
    },
};

pub const SocietyMemberNeedDecl = struct {
    name: []const u8,
    value: u32,
    rate: ?u32,
    provider: ?[]const u8,
};

pub const SocietyWorkDecl = struct { at: []const u8, every: u64, earn: u32, restock: bool };
pub const SocietyMerchantDecl = struct { post: []const u8, goods: []const u8 };

pub const SocietyMemberDecl = struct {
    name: []const u8,
    gold: u32,
    idle: []const u8,
    needs: []const SocietyMemberNeedDecl,
    routine_activity: ?[]const u8,
    stops: []const []const u8,
    period: u64,
    work: ?SocietyWorkDecl,
    merchant: ?SocietyMerchantDecl,
    broadcaster: bool,
    enforcer: bool = false,
    owns: []const []const u8,
    carries: []const []const u8,
};

pub const SocietyDecl = struct {
    name: []const u8,
    needs: []const SocietyNeedDecl,
    members: []const SocietyMemberDecl,
    enforcer: ?[]const u8,
    holding: ?[]const u8,
    gathering: []const u8,
    flight_to: []const u8,
    flight_then: ?[]const u8,
    flight_every: u64,
    friends: []const [2][]const u8,
    radii: [4]i32 = .{ 14, 12, 15, 14 },
    grudge_ticks: [2]u64 = .{ 60, 50 },
    warrant_priority: u16 = 10,
    currency_unit: []const u8 = "g",
    relations: [14][]const u8 = .{
        "Gold",    "Activity",   "Tending",    "Friend",    "Rival",      "Grudge",     "Owns",
        "Carries", "StolenFrom", "CrimeScene", "Witnessed", "KnowsRumor", "WarrantFor", "Arrested",
    },
};

pub const DuelPairDecl = struct {
    name: []const u8,
    challenge: []const u8,
    reply: []const u8,
    variants: []const []const u8,
};

pub const FatigueStageDecl = struct {
    relation: []const u8,
    at: u32,
    ttl: u64,
    label: []const u8,
};

pub const DuelTierDecl = struct { opponent: []const u8, tier: u32 };

/// Fallback lines one duel may declare; `duel.MAX_FALLBACKS` is defined from this so the
/// parser and the runtime agree without the parser importing the duel module.
pub const DUEL_MAX_FALLBACKS: usize = 8;

pub const DuelDecl = struct {
    name: []const u8,
    pairs: []const DuelPairDecl,
    /// Each `fallback` line appends one; the duel rotates through them (D-076).
    fallbacks: []const []const u8,
    win_at: ?u32,
    relations: [7][]const u8 = .{ "HeardChallenge", "MasteredReply", "Counters", "VariantOf", "DuelTier", "Advantage", "DuelsWon" },
    tiers: []const DuelTierDecl,
    fatigue_count_relation: []const u8,
    fatigue_calm_label: []const u8,
    fatigue_stages: []const FatigueStageDecl,
    /// `deal among <Name>, ...` (P50-11, D-226): the fighters the engine deals knowledge to.
    deal: []const []const u8 = &.{},
    /// `stumped <Name>: "line", ...` (D-226): a fighter's own lines when it has no comeback.
    stumped: []const DuelStumpedDecl = &.{},
};

pub const DuelStumpedDecl = struct {
    fighter: []const u8,
    lines: []const []const u8,
};

pub const DegradationStageDecl = struct {
    name: []const u8,
    duration_ticks: u64,
};

pub const DegradationVesselDecl = struct {
    name: []const u8,
    capacity: u32,
    initial_volume: u32,
    initial_stage: []const u8,
};

/// `degradation` owns the complete script authority for one container profile.
pub const DegradationDecl = struct {
    name: []const u8,
    substance: []const u8,
    stages: []const DegradationStageDecl,
    vessels: []const DegradationVesselDecl,
    spill_per_moving_tick: u32 = 0,
    relations: [5][]const u8 = .{ "Contains", "Volume", "ContainerStage", "ContainerExposure", "ContainerFailedAt" },
};

/// One attribute rectangle in a grid's initial layout (P25-01). A single cell has width and
/// height 1.
pub const GridRectDecl = struct {
    attribute: []const u8,
    x: u32,
    y: u32,
    width: u32 = 1,
    height: u32 = 1,
};

/// Moves a scene mark to the centre of a grid cell, tying the waypoint graph to the grid.
pub const GridPlaceDecl = struct {
    mark: []const u8,
    x: u32,
    y: u32,
    /// `place <Mark> <x> <y> up <N>` (D-229): world units above the cell centre.
    up: u32 = 0,
    /// The `place` line in the expanded text, for a refusal that names it (D-201).
    line: u32 = 0,
};

/// `grid <Name> in <Room>:` owns one room's discrete overlay and its initial cell layout.
pub const GridDecl = struct {
    name: []const u8,
    room: []const u8,
    width: u32,
    height: u32,
    cell_size: u32,
    origin_x: i32 = 0,
    origin_y: i32 = 0,
    rects: []const GridRectDecl,
    places: []const GridPlaceDecl,
    /// Automata rates (P25-02); zero disables a rule.
    burn_ticks: u32 = 0,
    spread_ticks: u32 = 0,
    dissipate_ticks: u32 = 0,
    flow_ticks: u32 = 0,
    /// The `grid` line and the block's last line, in the expanded text; the grid editor
    /// rewrites lines `line` to `end_line` (D-201).
    line: u32 = 0,
    end_line: u32 = 0,
};

/// One agenda trigger line (P33-01, D-056): `requires` must hold, `unless` must not. `_` is a
/// wildcard; a one-argument pattern matches any object.
pub const AgendaClauseDecl = struct {
    pattern: FactPattern,
    negated: bool,
};

/// `command <Cue>: "frame"` adds a typed-command frame (P26-01, D-057).
pub const CommandDecl = struct {
    cue: []const u8,
    text: []const u8,
};

/// `alias <Entity>: "phrase", "phrase"` adds words a typed noun may use (P26-01, D-057).
pub const AliasDecl = struct {
    entity: []const u8,
    phrases: []const []const u8,
};

/// `agenda <Name>:` owns one actor's intention to intercept a target.
pub const AgendaDecl = struct {
    name: []const u8,
    actor: []const u8,
    target: []const u8,
    priority: u16 = 0,
    cooldown_ticks: u32 = 0,
    once: bool = false,
    clauses: []const AgendaClauseDecl,
};

/// One `hint <tier> "text"` line: authored text for a generated tier (P44-01, D-134).
pub const GoalHintDecl = struct {
    tier: u32,
    text: []const u8,
};

/// One `need <Name> [after <Need>...]:` block: the fact pattern that satisfies it, its
/// prerequisites, the room the room tier names, and any authored text.
pub const GoalNeedDecl = struct {
    name: []const u8,
    pattern: FactPattern,
    after: []const []const u8 = &.{},
    room: ?[]const u8 = null,
    hints: []const GoalHintDecl = &.{},
};

/// `goal <Name>:` owns the needs a player meets to close one line of investigation
/// (P44-01, D-134). Need and prerequisite order is declaration order, which is the tie-break
/// the hint search uses.
pub const GoalDecl = struct {
    name: []const u8,
    needs: []const GoalNeedDecl,
};

/// One word of a `spellbook`, in its kind's declaration order (P44-04). The tier is that
/// position, counted from one.
pub const SpellWordDecl = struct {
    kind: spell_mod.Kind,
    name: []const u8,
};

/// One `spell <Name>: <Power>, <Element>, <Form>` row: a combination that resolves to the cue
/// named after it.
pub const SpellPatternDecl = struct {
    name: []const u8,
    power: []const u8,
    element: []const u8,
    form: []const u8,
};

/// `spellbook <Name>:` owns the word sets and the combinations they spell (P44-04). One book
/// per script; `src/spell.zig` owns validation and resolution.
/// The most `carry` and `keep` lines a branch takes (D-235).
pub const MAX_BRANCH_FACTS: usize = 8;
/// The most branches a script declares (D-235); one is open at a time.
pub const MAX_BRANCHES: usize = 4;

/// `branch <Name>:` (P50-13, D-235): a branch world a script opens with `open branch`. The
/// receiver lives through it; the loop closes when the keystone stands on the convergence mark
/// and `ConvergenceReady` or `LoopClosed` holds; the branch tears after `ticks` ticks. `carry`
/// facts are written to the real world when the loop closes, and facts matching a `keep` line
/// are copied back from the branch then.
pub const BranchDecl = struct {
    name: []const u8,
    line: u32,
    receiver: []const u8 = "",
    keystone: []const u8 = "",
    scene: []const u8 = "",
    mark: []const u8 = "",
    ticks: u32 = 0,
    carry: []const FactPattern = &.{},
    keep: []const FactPattern = &.{},
};

pub const SpellbookDecl = struct {
    name: []const u8,
    words: []const SpellWordDecl,
    spells: []const SpellPatternDecl,
    /// `at <Prop>` (D-231): the prop whose USE or TALK opens the engine's word menu, and the
    /// target every cast from it or the command bar fires at. Null without the line.
    at: ?[]const u8 = null,
    at_token: Token = undefined,
};

/// One trigger or scoring line of a `decision` (P44-05). `negated` lines are `unless`.
pub const DecisionClauseDecl = struct {
    pattern: FactPattern,
    negated: bool,
};

/// One `picks <N> when <clause>` or `drops <N> when <clause>` line of an option. `points` is
/// signed: a drop is stored negative so the module sums one kind of line.
pub const DecisionPickDecl = struct {
    points: i32,
    pattern: FactPattern,
    negated: bool,
};

/// One `option <Name>:` block. The name is what the actor must know to be offered it.
pub const DecisionOptionDecl = struct {
    name: []const u8,
    picks: []const DecisionPickDecl,
};

/// `decision <Name>:` offers an actor the options it knows and fires one cue with the winner
/// (P44-05). `src/decision.zig` owns validation and scoring.
pub const DecisionDecl = struct {
    name: []const u8,
    actor: []const u8,
    cue: []const u8,
    clauses: []const DecisionClauseDecl,
    options: []const DecisionOptionDecl,
    /// The block's first and last lines, in the expanded text (P47-13, D-203).
    line: u32 = 0,
    end_line: u32 = 0,
};

/// `axis <Virtue> between <Pole> and <Pole>` declares a value axis (P45-01, D-144). The virtue
/// names the axis and its property relation; +10 is the virtue held fully, and the two poles
/// name the ways it fails. The engine names no axis: every one comes from a script.
pub const AxisDecl = struct {
    name: []const u8,
    poles: [2][]const u8,
    /// `drift step N` indented under the axis (P48-13, D-183); null keeps the default.
    drift_step: ?u8 = null,
    /// The `axis` line and the last line under it, in the expanded text (P47-05, D-202).
    line: u32 = 0,
    end_line: u32 = 0,
};

/// One `leans <N> toward <Axis> when|unless <Fact>` line of a dilemma (P45-03).
pub const DilemmaLeanDecl = struct {
    points: u32,
    toward: []const u8,
    pattern: FactPattern,
    negated: bool,
};

/// One `drifts <N> toward|away from <Axis> when|unless <Fact>` line (P45-04, D-148).
pub const DilemmaDriftDecl = struct {
    points: u32,
    away: bool,
    axis: []const u8,
    pattern: FactPattern,
    negated: bool,
};

/// One `appeals <N> to <Value> [toward <Axis>]` line (P45-05, D-149). Without `toward` the value
/// is one of the two weighed axes and the appeal leans toward it; with `toward`, any declared
/// value may be appealed to and the appeal leans toward the named weighed axis.
pub const DilemmaAppealDecl = struct {
    points: u32,
    axis: []const u8,
    toward: []const u8,
    at: Token,
};

/// One tier's `"line" -> Action`.
pub const DilemmaResponseDecl = struct {
    line: []const u8,
    action: []const u8,
};

/// `dilemma <Name>:` weighs an axis against a counter-axis and answers by tier (P45-03, D-146).
/// `responses` is indexed by `dilemma.Tier`; the parser refuses a block that misses a tier.
pub const DilemmaDecl = struct {
    name: []const u8,
    actor: []const u8,
    cue: []const u8,
    clauses: []const DecisionClauseDecl,
    axis: []const u8,
    counter: []const u8,
    leans: []const DilemmaLeanDecl,
    drifts: []const DilemmaDriftDecl,
    appeals: []const DilemmaAppealDecl,
    responses: [dilemma_mod.TIER_COUNT]DilemmaResponseDecl,
    /// `tiers S and M` and `drift cap N` (P48-13, D-183); null keeps the defaults.
    tiers: ?[2]u8 = null,
    drift_cap: ?u8 = null,
    /// The block's first and last lines, in the expanded text (P47-13, D-203).
    line: u32 = 0,
    end_line: u32 = 0,
};

/// `red lines <Character>: <Option>, <Option>` lists options a character never takes in any
/// decision (P45-02, D-145).
pub const RedLinesDecl = struct {
    actor: []const u8,
    options: []const []const u8,
    /// The `red lines` line, in the expanded text (P47-13, D-203).
    line: u32 = 0,
};

/// `path <Name>:` owns the facts and routines available to one operational approach
/// (P24-01). One path is selected at runtime; the others stay muted.
pub const PathDecl = struct {
    name: []const u8,
    facts: []const Stmt,
    routines: []const Routine,
};

/// One `palette:` line (P46-03, D-155): a quoted code and a colour, or `transparent`.
pub const PaletteEntry = struct { code: Token, colour: ?image_mod.Colour };

/// An `image <Name> [frames <W>x<H>]:` block as written: its rows are resolved against the
/// palette once the whole script is read, so the palette may come later in the file.
pub const ImageSource = struct {
    name: []const u8,
    at: Token,
    frame_width: u32 = 0,
    frame_height: u32 = 0,
    frames_at: ?Token = null,
    rows: []const Token,
    /// `from "<file>.png"` in place of rows (P46-04).
    file: ?Token = null,
};

pub const StepSource = struct { frame: u32, duration: u32, at: Token };

/// A `sprite <Person or Prop>: <Image>` block with its animation lines.
pub const SpriteSource = struct {
    target: []const u8,
    at: Token,
    image: Token,
    animations: [image_mod.ANIM_COUNT][]const StepSource = @splat(@as([]const StepSource, &.{})),
    mirror: image_mod.MirrorSet = 0,
};

/// Art resolved from the declarations above: pixels are palette indices, and bindings name
/// their scene or entity by text for codegen to intern. Everything is in the parser's arena.
pub const ArtDecl = struct {
    palette: []const image_mod.Colour = &.{},
    /// The codes the `palette:` block declared, in order; colours a PNG added have none. Read
    /// by `bespoke import` so new codes do not collide with a script's own (P46-04).
    palette_codes: []const []const u8 = &.{},
    images: []const image_mod.Image = &.{},
    backdrops: []const BackdropBinding = &.{},
    sprites: []const SpriteBinding = &.{},
    areas: []const AreaBinding = &.{},
    looks: []const LookBinding = &.{},
    parts: []const PartBinding = &.{},
    cycles: []const image_mod.ColourCycle = &.{},
    layers: []const LayerBinding = &.{},
    scalers: []const ScalerBinding = &.{},
    walk_areas: []const WalkAreaBinding = &.{},
    walk_tos: []const WalkToBinding = &.{},
    /// Palette effects (P62-05, D-299).
    shades: []const ShadeBinding = &.{},
    palettes: []const PaletteBinding = &.{},
    fade: u16 = 0,
};
/// A `shade <Name>: "c" ... to <percent>` line, its codes resolved to colours (D-299).
pub const ShadeBinding = struct { name: []const u8, percent: u8, colours: []const image_mod.Colour };
/// A `palette <Name> [over N]:` block, its codes resolved to the base colours they recolour.
pub const PaletteBinding = struct { name: []const u8, over: u16, recolours: []const image_mod.Recolour };
/// A room's `walk to` line, naming its prop (P62-02, D-295).
pub const WalkToBinding = struct { prop: []const u8, point: image_mod.ArtPoint, facing: ?image_mod.Direction };
/// A room's `walk area` line, named by its scene (P60-05, D-282).
pub const WalkAreaBinding = struct { scene: []const u8, points: []const image_mod.ArtPoint, name: []const u8 = "", facing: ?image_mod.Direction = null, scale: ?RoomScale = null, height: i16 = 0 };
/// A room's `scale` line, named by its scene (P60-03, D-280).
pub const ScalerBinding = struct { scene: []const u8, far_y: u16, far_pct: u16, near_y: u16, near_pct: u16 };
/// A scene's `layers:` image and its room's colour lines (P60-02, D-279), checked.
pub const LayerBinding = struct { scene: []const u8, image: u16, rules: []const RoomLayerRule };
/// A `shade` line as written (D-299).
pub const ShadeSource = struct { at: Token, name: Token, codes: []const Token, percent: u32, percent_at: Token };
/// A `palette <Name>` block as written (D-299).
pub const AltPaletteSource = struct { at: Token, name: Token, over: u32, over_at: ?Token, entries: []const PaletteEntry };
/// One `cycle "a" "b" ... [every N]` declaration (P49-01, D-190).
pub const CycleSource = struct {
    at: Token,
    codes: []const Token,
    every: u32 = image_mod.DEFAULT_CYCLE_INTERVAL,
    every_at: ?Token = null,
};
/// `area <Prop>: x y w h` in art pixels (P46-05, D-158).
pub const AreaBinding = struct { target: []const u8, x: u16, y: u16, w: u16, h: u16, at: Token };
pub const BackdropBinding = struct { scene: []const u8, image: u16 };
pub const SpriteBinding = struct { target: []const u8, image: u16, animations: [image_mod.ANIM_COUNT][]const image_mod.Step, mirror: image_mod.MirrorSet = 0 };
/// `look <Name>: <Image>` with its animation lines (P48-11, D-181).
pub const LookSource = struct {
    name: []const u8,
    at: Token,
    image: Token,
    animations: [image_mod.ANIM_COUNT][]const StepSource = @splat(@as([]const StepSource, &.{})),
    mirror: image_mod.MirrorSet = 0,
};
pub const LookBinding = struct { name: []const u8, image: u16, animations: [image_mod.ANIM_COUNT][]const image_mod.Step, mirror: image_mod.MirrorSet = 0 };
/// `part <Part> of <Host> at <dx> <dy>` (P48-11, D-181).
pub const PartBinding = struct { part: []const u8, host: []const u8, dx: i16, dy: i16, at: Token };

pub const NameDecl = struct {
    entity: []const u8,
    text: []const u8,
    /// The `name` line, in the expanded text (P47-05, D-202).
    line: u32 = 0,
    /// Given in a `scene` header (D-216), not on a `name` line of its own.
    header: bool = false,
};

/// A top-level `remember` statement's relation, arguments, and line, for a tool that edits a
/// starting value in place (P47-05, D-202).
pub const InitialFactLine = struct { relation: []const u8, args: []const []const u8, line: u32 };
pub const PhraseDecl = struct { key: []const u8, text: []const u8 };
/// `region <Name>: <Room>, <Room>...` (P59-03, D-273): rooms that share `Here(<Name>)`,
/// `on enter`/`on leave` at the region's edge, and room hooks.
pub const RegionDecl = struct { name: []const u8, rooms: []const []const u8, line: u32 };
/// One line of a `respond <Prop>:` table (P59-02, D-272): what the prop answers a cue with
/// when no handler fires. An empty `cue` is the `otherwise:` line. A line with a `speaker`
/// (D-276) is spoken instead: the parser also adds the one-line handler it stands for, and
/// codegen leaves it out of the reply table.
pub const ResponseDecl = struct { entity: []const u8, cue: []const u8, text: []const u8, line: u32, speaker: []const u8 = "" };

/// One row of a `text <Name>:` block (P73-03, D-338): its condition, or none for the `else:`
/// row, and the words said when it is the first row that holds.
pub const TextRow = struct { cond: ?Expr, text: []const u8 };
/// `text <Name>:` (P73-03, D-338): words a `say` line writes as `{Name}`, chosen as the line is
/// said from the first row whose condition holds. Codegen writes the chosen row into the line.
pub const TextDecl = struct { name: []const u8, rows: []const TextRow, line: u32 };

/// Where a game shows its `say` lines (P72-03, D-332). `log` is the message log under the stage,
/// as every game before 1.10 did. `click` also shows each line in a message box that waits for a
/// click, holding a realtime clock while it waits. `timed` shows the box for the line's talk
/// time and lets the clock run. Presentation only: the world and saves never see it.
pub const SpeechMode = enum(u8) { log = 0, click = 1, timed = 2, above = 3 };

pub const AST = struct {
    /// Pixel art and what it is attached to (P46-03, D-155).
    art: ArtDecl = .{},
    /// `room <Scene>:` blocks (P47-11, D-199), checked; in the parser's allocator.
    rooms: []const RoomDecl = &.{},
    /// `dialogue <Name>:` blocks (P47-15, D-206), their bodies expanded; parser's allocator.
    dialogues: []const DialogueDecl = &.{},
    /// `save version N` (P48-08, D-162); 1 when the script declares none.
    save_version: ?u32 = null,
    /// `rewinds reroll` (P48-14, D-184): a rewind keeps the dice going.
    rewinds_reroll: bool = false,
    /// `clock: turns` (P48-22, D-188): the clock moves only when the player acts.
    turn_clock: ?bool = null,
    /// `speech: click`, `timed`, `above`, or `log` (P72-03, D-332, P72-04, D-352): where `say` lines are shown.
    speech: ?SpeechMode = null,
    /// `cards: centred` or `cards: bottom` (P74-30, D-376): where dialogue and message cards sit.
    cards_centred: ?bool = null,
    /// `log: fades` (true) or `log: stays` (P74-29, D-379), and its line. Null fades under
    /// `speech: log` (P76-06, D-388).
    log_fades: ?bool = null,
    log_line: u32 = 0,
    /// `title "Signal 47"` (P76-07, D-390): what the opening card says. Empty for `title: none`,
    /// a game with no opening card; null when the script says neither.
    title: ?[]const u8 = null,
    /// The game's `status:` line at the top level (P74-19, D-368).
    status: ?StatusDecl = null,
    /// `hearing: room` (P73-06, D-343): a person's line is heard only in the room on stage.
    hearing_room: ?bool = null,
    /// `name <Thing>: "<text>"` lines (P48-09, D-179).
    display_names: std.ArrayListUnmanaged(NameDecl) = .empty,
    /// `look <Thing>: "text"` (P50-14, D-214): what LOOK says of a prop no handler answers.
    look_texts: std.ArrayListUnmanaged(NameDecl) = .empty,
    /// `respond <Prop>:` tables (P59-02, D-272), one entry per cue named, in source order.
    responses: std.ArrayListUnmanaged(ResponseDecl) = .empty,
    /// `region` lines (P59-03, D-273), in source order; room lists in the parser's allocator.
    regions: std.ArrayListUnmanaged(RegionDecl) = .empty,
    /// `player <Name>` (P50-14, D-214): the actor clicks and typed commands act for.
    player: ?NameDecl = null,
    /// `profile "<key>"` (P74-09, D-360): names the store kept relations live in; `text` holds
    /// the key.
    profile: ?NameDecl = null,
    speeds: std.ArrayListUnmanaged(SpeedDecl) = .empty,
    /// `party <Name>, <Name>...` (P50-25, D-222): the characters the player switches between,
    /// in portrait order; `party_line` is its line.
    party: std.ArrayListUnmanaged([]const u8) = .empty,
    party_line: u32 = 0,
    /// `button <Cue>: "<Label>" [key <K>]` lines (P50-24, D-221), in source order.
    buttons: std.ArrayListUnmanaged(command_mod.ButtonDecl) = .empty,
    /// `verbset <Name>:` blocks (P68-01, D-319), in declaration order.
    verbsets: std.ArrayListUnmanaged(command_mod.VerbSetDecl) = .empty,
    /// `phrase <Key>: "<text>"` lines (P48-09, D-179), already checked against the phrase table.
    phrases: std.ArrayListUnmanaged(PhraseDecl) = .empty,
    /// `text <Name>:` blocks (P73-03, D-338), in declaration order.
    texts: std.ArrayListUnmanaged(TextDecl) = .empty,
    entities: std.array_list.Managed([]const u8),
    relations: std.array_list.Managed(RelationDecl),
    initial_stmts: std.array_list.Managed(Stmt),
    routines: std.array_list.Managed(Routine),
    cue_handlers: std.array_list.Managed(CueHandler),
    when_rules: std.array_list.Managed(WhenRule),
    scenes: std.array_list.Managed([]const u8),
    scene_defs: std.array_list.Managed(SceneDef),
    cast: std.array_list.Managed([]const u8),
    props: std.array_list.Managed([]const u8),
    marks: std.array_list.Managed([]const u8),
    drafts: std.array_list.Managed(DraftDecl),
    societies: std.array_list.Managed(SocietyDecl),
    duels: std.array_list.Managed(DuelDecl),
    degradations: std.array_list.Managed(DegradationDecl),
    paths: std.array_list.Managed(PathDecl),
    grids: std.array_list.Managed(GridDecl),
    agendas: std.array_list.Managed(AgendaDecl),
    goals: std.array_list.Managed(GoalDecl),
    spellbooks: std.array_list.Managed(SpellbookDecl),
    /// `branch <Name>:` blocks (P50-13, D-235), in source order.
    branches: std.ArrayListUnmanaged(BranchDecl) = .empty,
    decisions: std.array_list.Managed(DecisionDecl),
    axes: std.array_list.Managed(AxisDecl),
    red_lines: std.array_list.Managed(RedLinesDecl),
    dilemmas: std.array_list.Managed(DilemmaDecl),
    commands: std.array_list.Managed(CommandDecl),
    aliases: std.array_list.Managed(AliasDecl),
    /// Script music in declaration order (P28-03, D-062). Strings borrow the source.
    scores: std.array_list.Managed(mml.ScoreDecl),
    /// Script-declared custom FM instruments in declaration order (P53-04, D-257).
    fm_patches: std.array_list.Managed(mml.FmPatchDecl),
    /// Script-declared custom SID instruments in declaration order (P54-04, D-258).
    sid_patches: std.array_list.Managed(mml.SidPatchDecl),
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) AST {
        return AST{
            .entities = std.array_list.Managed([]const u8).init(allocator),
            .relations = std.array_list.Managed(RelationDecl).init(allocator),
            .initial_stmts = std.array_list.Managed(Stmt).init(allocator),
            .routines = std.array_list.Managed(Routine).init(allocator),
            .cue_handlers = std.array_list.Managed(CueHandler).init(allocator),
            .when_rules = std.array_list.Managed(WhenRule).init(allocator),
            .scenes = std.array_list.Managed([]const u8).init(allocator),
            .scene_defs = std.array_list.Managed(SceneDef).init(allocator),
            .cast = std.array_list.Managed([]const u8).init(allocator),
            .props = std.array_list.Managed([]const u8).init(allocator),
            .marks = std.array_list.Managed([]const u8).init(allocator),
            .drafts = std.array_list.Managed(DraftDecl).init(allocator),
            .societies = std.array_list.Managed(SocietyDecl).init(allocator),
            .duels = std.array_list.Managed(DuelDecl).init(allocator),
            .degradations = std.array_list.Managed(DegradationDecl).init(allocator),
            .paths = std.array_list.Managed(PathDecl).init(allocator),
            .grids = std.array_list.Managed(GridDecl).init(allocator),
            .agendas = std.array_list.Managed(AgendaDecl).init(allocator),
            .goals = std.array_list.Managed(GoalDecl).init(allocator),
            .spellbooks = std.array_list.Managed(SpellbookDecl).init(allocator),
            .decisions = std.array_list.Managed(DecisionDecl).init(allocator),
            .axes = std.array_list.Managed(AxisDecl).init(allocator),
            .red_lines = std.array_list.Managed(RedLinesDecl).init(allocator),
            .dilemmas = std.array_list.Managed(DilemmaDecl).init(allocator),
            .commands = std.array_list.Managed(CommandDecl).init(allocator),
            .aliases = std.array_list.Managed(AliasDecl).init(allocator),
            .scores = std.array_list.Managed(mml.ScoreDecl).init(allocator),
            .fm_patches = std.array_list.Managed(mml.FmPatchDecl).init(allocator),
            .sid_patches = std.array_list.Managed(mml.SidPatchDecl).init(allocator),
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *AST) void {
        self.display_names.deinit(self.allocator);
        self.look_texts.deinit(self.allocator);
        self.responses.deinit(self.allocator);
        self.regions.deinit(self.allocator);
        self.speeds.deinit(self.allocator);
        self.buttons.deinit(self.allocator);
        self.verbsets.deinit(self.allocator);
        self.party.deinit(self.allocator);
        self.phrases.deinit(self.allocator);
        self.texts.deinit(self.allocator);
        self.entities.deinit();
        self.relations.deinit();
        self.initial_stmts.deinit();
        self.routines.deinit();
        self.cue_handlers.deinit();
        self.when_rules.deinit();
        self.scenes.deinit();
        for (self.scene_defs.items) |*sd| {
            sd.deinit();
        }
        self.scene_defs.deinit();
        self.cast.deinit();
        self.props.deinit();
        self.marks.deinit();
        self.drafts.deinit();
        self.societies.deinit();
        self.duels.deinit();
        self.degradations.deinit();
        self.paths.deinit();
        self.grids.deinit();
        self.agendas.deinit();
        self.goals.deinit();
        self.spellbooks.deinit();
        self.decisions.deinit();
        self.axes.deinit();
        self.red_lines.deinit();
        self.dilemmas.deinit();
        self.commands.deinit();
        self.aliases.deinit();
        self.scores.deinit();
        self.fm_patches.deinit();
        self.sid_patches.deinit();
    }
};

pub const Diagnostic = diagnostic_mod.Diagnostic;

/// Source position of an arrival rule's mark, kept so undeclared marks report where they were used.
const ArrivalRef = struct {
    mark: []const u8,
    line: u32,
    column: u32,
};

/// Source position of a `play score` statement, so an undeclared score reports where it was
/// played; scores may be declared after the statement that plays them.
const ScoreRef = struct {
    score: []const u8,
    line: u32,
    column: u32,
};

const ScorePartCheck = struct {
    name: []const u8,
    index: usize,
    tok: Token,
};

pub const MAX_STMT_DEPTH: usize = 64;

pub const Parser = struct {
    lexer: *Lexer,
    current: Token,
    allocator: std.mem.Allocator,
    diagnostic: ?Diagnostic = null,
    suggestion: ?[]const u8 = null,
    stmt_depth: usize = 0,
    /// `limit` lines (P48-13, D-183), and every item a limit counts, checked once the whole
    /// script is read so a `limit` line may come anywhere. `value` is the item's place among
    /// its owner's items, or a hint's tier.
    limit_lines: std.ArrayListUnmanaged(struct { kind: limits_mod.Kind, value: usize, at: Token }) = .empty,
    counted: std.ArrayListUnmanaged(struct { kind: limits_mod.Kind, value: usize, at: Token }) = .empty,
    diag_buf: [256]u8 = undefined,
    weave_refs: std.array_list.Managed(WeaveRef),
    run_refs: std.ArrayListUnmanaged(RunRef) = .empty,
    arrival_refs: std.array_list.Managed(ArrivalRef),
    score_refs: std.array_list.Managed(ScoreRef),
    score_part_checks: std.ArrayListUnmanaged(ScorePartCheck) = .empty,
    /// Art declarations as written, resolved at the end of `parse_program` (P46-03).
    palette_at: ?Token = null,
    /// Where `image X from "file"` reads from; null outside the command line (P46-04).
    files: ?FileSource = null,
    palette_src: std.ArrayListUnmanaged(PaletteEntry) = .empty,
    image_srcs: std.ArrayListUnmanaged(ImageSource) = .empty,
    sprite_srcs: std.ArrayListUnmanaged(SpriteSource) = .empty,
    area_srcs: std.ArrayListUnmanaged(AreaBinding) = .empty,
    look_srcs: std.ArrayListUnmanaged(LookSource) = .empty,
    part_srcs: std.ArrayListUnmanaged(PartBinding) = .empty,
    cycle_srcs: std.ArrayListUnmanaged(CycleSource) = .empty,
    shade_srcs: std.ArrayListUnmanaged(ShadeSource) = .empty,
    alt_palette_srcs: std.ArrayListUnmanaged(AltPaletteSource) = .empty,
    fade: ?u32 = null,
    fade_at: ?Token = null,
    room_srcs: std.ArrayListUnmanaged(RoomDecl) = .empty,
    /// The line of the last token `advance` consumed (P47-13, D-203).
    last_line: u32 = 0,
    /// Where the last token `advance` consumed ends in the source, which `upgrade` edits by.
    last_end: usize = 0,
    /// `dialogue` blocks as written, in source order (P47-15, D-206).
    dialogue_srcs: std.ArrayListUnmanaged(DialogueDecl) = .empty,
    /// Top-level `remember` lines in source order (P47-05, D-202).
    initial_fact_lines: std.ArrayListUnmanaged(InitialFactLine) = .empty,
    /// Every fact pattern's relation and argument count, checked against declarations after parsing (P74-01).
    fact_uses: std.ArrayListUnmanaged(FactUse) = .empty,
    /// Set for `bespoke upgrade` (P76-08, D-392): a spelling 2.0 removed is read as 1.x read it
    /// and noted in `edits`. Off, it is an error where it stands.
    upgrading: bool = false,
    edits: std.ArrayListUnmanaged(Edit) = .empty,

    /// One change `bespoke upgrade` makes: `text` in place of the source bytes from `start` to `end`.
    pub const Edit = struct {
        start: usize,
        end: usize,
        text: []const u8,
        /// Whether this is the edit counted for its spelling, since some take two (`[` and `]`).
        counts: bool = true,
    };

    pub fn init(allocator: std.mem.Allocator, lexer: *Lexer) !Parser {
        var p = Parser{
            .lexer = lexer,
            // A defined token before the first `advance`, which reads the tag of the token it
            // leaves behind to track `last_line` (D-203); `undefined` here tripped ReleaseSafe.
            .current = .{ .tag = .eof, .slice = "", .line = 0, .col = 0 },
            .allocator = allocator,
            .diagnostic = null,
            .diag_buf = undefined,
            .weave_refs = std.array_list.Managed(WeaveRef).init(allocator),
            .arrival_refs = std.array_list.Managed(ArrivalRef).init(allocator),
            .score_refs = std.array_list.Managed(ScoreRef).init(allocator),
        };
        try p.advance();
        return p;
    }

    pub fn set_error(self: *Parser, comptime fmt: []const u8, args: anytype) error{UnexpectedToken} {
        return self.error_at(self.current, fmt, args);
    }

    /// Meets a spelling 2.0 removed (P76-08, D-392). Returns only while upgrading.
    fn removed(self: *Parser, tok: Token, message: []const u8) error{RemovedSpelling}!void {
        if (self.upgrading) return;
        self.record_error(tok, "{s}", .{message});
        return error.RemovedSpelling;
    }

    /// Notes one change. The parser reads some statements twice while it looks ahead, so a
    /// change already noted at a place is not noted again.
    fn edit(self: *Parser, start: usize, end: usize, text: []const u8, counts: bool) !void {
        for (self.edits.items) |e| if (e.start == start and e.end == end) return;
        try self.edits.append(self.allocator, .{ .start = start, .end = end, .text = text, .counts = counts });
    }

    /// Where a token starts in the source.
    fn offset_of(self: *const Parser, tok: Token) usize {
        var at: usize = 0;
        var line: u32 = 1;
        while (line < tok.opening_line()) : (line += 1) at = std.mem.indexOfScalarPos(u8, self.lexer.source, at, '\n').? + 1;
        return at + tok.col - 1;
    }

    fn blank(c: u8) bool {
        return c == ' ' or c == '\t';
    }

    /// A word in place of a symbol from `start` to `end`, spaced from what it touches.
    fn edit_word(self: *Parser, start: usize, end: usize, comptime word: []const u8) !void {
        const src = self.lexer.source;
        const before = start > 0 and !std.ascii.isWhitespace(src[start - 1]) and src[start - 1] != '(' and src[start - 1] != '!';
        const after = end < src.len and !std.ascii.isWhitespace(src[end]);
        try self.edit(start, end, if (before and after) " " ++ word ++ " " else if (before) " " ++ word else if (after) word ++ " " else word, true);
    }

    /// Takes a word out with the spaces after it.
    fn edit_out(self: *Parser, tok: Token) !void {
        const src = self.lexer.source;
        const start = self.offset_of(tok);
        var end = start + tok.slice.len;
        while (end < src.len and blank(src[end])) end += 1;
        try self.edit(start, end, "", true);
    }

    /// A `!` written for `not`. A score's `while` keeps `!` (D-392), so it does not ask.
    fn old_bang(self: *Parser) !void {
        const tok = self.current;
        if (!std.mem.eql(u8, tok.slice, "!")) return;
        try self.removed(tok, "BeSpoke 2.0 removed '!' in conditions; write 'not'");
        const at = self.offset_of(tok);
        try self.edit_word(at, at + 1, "not");
    }

    /// The comma between two facts.
    fn old_comma(self: *Parser) !void {
        const tok = self.current;
        if (tok.tag != .comma) return;
        try self.removed(tok, OLD_COMMA);
        const at = self.offset_of(tok);
        try self.edit_word(at, at + 1, "and");
    }

    /// Passes the colon of `scene: Name` or `transition to scene: Name`; true when there was one.
    fn old_scene_colon(self: *Parser, message: []const u8) !bool {
        const tok = self.current;
        if (tok.tag != .colon) return false;
        try self.removed(tok, message);
        const src = self.lexer.source;
        const at = self.offset_of(tok);
        const spaced = at + 1 < src.len and std.ascii.isWhitespace(src[at + 1]);
        try self.edit(at, at + 1, if (spaced) "" else " ", true);
        try self.advance();
        return true;
    }

    /// `say Scene:`, once the parser stands at the words after the colon, whose end is `colon`.
    fn old_say_scene(self: *Parser, say: Token, colon: usize) !void {
        if (!self.upgrading) return;
        const src = self.lexer.source;
        const start = self.offset_of(say);
        const words = self.offset_of(self.current);
        // The words may start on a later line, where `narrate` does not look for them. A comment
        // between the two stays, and `upgrade` then reports that the script needs a hand.
        const gap = std.mem.trim(u8, src[colon..words], " \t\r\n");
        try self.edit(start, if (gap.len == 0) words else colon, "narrate ", true);
    }

    /// The bare or parenthesised words of an old `say Scene:`, which `narrate` takes in quotes.
    fn quote_words(self: *Parser, start: usize, end: usize, text: []const u8) !void {
        if (!self.upgrading) return;
        try self.edit(start, end, try std.fmt.allocPrint(self.allocator, "\"{s}\"", .{text}), false);
    }

    fn error_at(self: *Parser, tok: Token, comptime fmt: []const u8, args: anytype) error{UnexpectedToken} {
        self.record_error(tok, fmt, args);
        return error.UnexpectedToken;
    }

    /// An error at the start of a line recorded earlier, for checks made after parsing.
    fn error_line(self: *Parser, line: u32, comptime fmt: []const u8, args: anytype) error{UnexpectedToken} {
        const msg = std.fmt.bufPrint(&self.diag_buf, fmt, args) catch "syntax error";
        self.diagnostic = .{ .line = line, .column = 1, .message = msg };
        return error.UnexpectedToken;
    }

    fn record_error(self: *Parser, tok: Token, comptime fmt: []const u8, args: anytype) void {
        const msg = std.fmt.bufPrint(&self.diag_buf, fmt, args) catch "syntax error";
        self.diagnostic = .{
            .line = tok.opening_line(),
            .column = tok.col,
            .message = msg,
        };
    }

    pub fn get_diagnostic(self: *const Parser) ?Diagnostic {
        return self.diagnostic;
    }

    fn advance(self: *Parser) !void {
        // The line of the last real token consumed, so a block's end is known once it is parsed.
        switch (self.current.tag) {
            .indent, .dedent, .newline, .eof => {},
            else => {
                self.last_line = @intCast(self.current.line);
                self.last_end = self.lexer.pos;
            },
        }
        self.current = try self.lexer.next();
        // Skip superfluous newlines
        while (self.current.tag == .newline) {
            self.current = try self.lexer.next();
        }
    }

    fn expect(self: *Parser, tag: TokenTag) !Token {
        if (self.current.tag != tag) {
            if (self.current.tag == .identifier) self.suggest_keyword(self.current.slice, &.{tag});
            if (self.current.slice.len == 0) {
                return self.set_error("expected {s}, found {s}", .{ token_label(tag), token_label(self.current.tag) });
            }
            return self.set_error("expected {s}, found '{s}'", .{ token_label(tag), self.current.slice });
        }
        const tok = self.current;
        try self.advance();
        return tok;
    }

    fn token_label(tag: TokenTag) []const u8 {
        const name = @tagName(tag);
        if (std.mem.startsWith(u8, name, "kw_")) {
            return switch (tag) {
                inline else => |t| if (comptime std.mem.startsWith(u8, @tagName(t), "kw_"))
                    "'" ++ @tagName(t)[3..] ++ "'"
                else
                    unreachable,
            };
        }
        return switch (tag) {
            .lparen => "'('",
            .rparen => "')'",
            .lbracket => "'['",
            .rbracket => "']'",
            .comma => "','",
            .colon => "':'",
            .gte => "'>='",
            .eof => "end of file",
            .indent => "an indented block",
            .dedent => "end of the indented block",
            .identifier => "a name",
            .number => "a number",
            .dice => "a dice expression such as 2d6",
            .string_literal => "a quoted string",
            else => name,
        };
    }

    fn suggest_keyword(self: *Parser, input: []const u8, allowed: []const TokenTag) void {
        const keywords = lexer_mod.keyword_map();
        var hints = Suggestions{};
        for (keywords.keys(), keywords.values()) |candidate, tag| {
            if (std.mem.indexOfScalar(TokenTag, allowed, tag) != null) hints.consider(input, candidate);
        }
        self.suggestion = hints.result();
    }

    /// `at <Mark>` after a quoted scene name in `transition to scene` (D-214). After an
    /// unquoted name the words are already part of it; codegen splits them.
    fn transition_mark(self: *Parser) !?[]const u8 {
        if (self.current.tag != .identifier or !std.mem.eql(u8, self.current.slice, "at")) return null;
        const at = self.current;
        try self.advance();
        if (self.current.line != at.line) return self.error_at(at, "'at' after a scene names the mark the player arrives on", .{});
        return try self.parse_name();
    }

    /// The quoted text that fits one row wherever it shows (a name, a label, the status line, an
    /// `ask` prompt), where a line break has no row to go to (P74-24, D-377).
    fn take_one_row(self: *Parser, comptime what: []const u8) ![]const u8 {
        const tok = try self.expect(.string_literal);
        if (text_limits.has_break(tok.slice)) return self.error_at(tok, what ++ " shows on one row, so it cannot hold a line break (\\n)", .{});
        return tok.slice;
    }

    /// The walker in a `walk` line: a name, stopping before the word `through` (D-342). A
    /// one-word name stays a slice of the source, as `parse_name` leaves it.
    fn take_walker_name(self: *Parser) ![]const u8 {
        if (self.current.tag == .string_literal) return (try self.expect(.string_literal)).slice;
        const first = try self.expect(.identifier);
        var buf = std.array_list.Managed(u8).init(self.allocator);
        while ((self.current.tag == .identifier or self.current.tag == .number) and self.current.line == first.line) {
            if (std.mem.eql(u8, self.current.slice, "through")) break;
            if (buf.items.len == 0) try buf.appendSlice(first.slice);
            try buf.append(' ');
            try buf.appendSlice(self.current.slice);
            try self.advance();
        }
        if (buf.items.len == 0) return first.slice;
        return try buf.toOwnedSlice();
    }

    fn parse_name(self: *Parser) ![]const u8 {
        // A quoted name is taken whole, so it may hold characters a word cannot, such as the
        // apostrophe in "Keeper's Lodge" (D-101). Unquoted names are unchanged.
        if (self.current.tag == .string_literal) return (try self.expect(.string_literal)).slice;
        return self.finish_name(try self.expect(.identifier));
    }

    /// Joins the rest of an unquoted name once its first word has been consumed.
    fn finish_name(self: *Parser, first_tok: Token) ![]const u8 {
        const first = first_tok.slice;
        const line = first_tok.line;
        if ((self.current.tag != .identifier and self.current.tag != .number) or self.current.line != line) {
            return first;
        }
        var buf = std.array_list.Managed(u8).init(self.allocator);
        try buf.appendSlice(first);
        while ((self.current.tag == .identifier or self.current.tag == .number) and self.current.line == line) {
            try buf.append(' ');
            try buf.appendSlice(self.current.slice);
            try self.advance();
        }
        return try buf.toOwnedSlice();
    }

    pub fn parse_program(self: *Parser) !AST {
        var ast = AST.init(self.allocator);

        while (self.current.tag != .eof) {
            switch (self.current.tag) {
                .kw_entity => {
                    try self.advance(); // consume 'entity'
                    while (true) {
                        const name = (try self.expect(.identifier)).slice;
                        try ast.entities.append(name);
                        if (self.current.tag == .comma) {
                            try self.advance();
                        } else break;
                    }
                },
                .kw_relation, .kw_property => try ast.relations.append(try self.parse_relation_decl(false)),
                .kw_remember => {
                    const remember_line: u32 = @intCast(self.current.line);
                    const stmt = try self.parse_remember_stmt();
                    try ast.initial_stmts.append(stmt);
                    if (stmt == .remember) try self.initial_fact_lines.append(self.allocator, .{ .relation = stmt.remember.relation, .args = stmt.remember.args, .line = remember_line });
                },
                .kw_transition => {
                    const transition_line: u32 = @intCast(self.current.line);
                    const transition_col: u32 = @intCast(self.current.col);
                    try self.advance(); // consume 'transition'
                    _ = try self.expect(.kw_to);
                    _ = try self.expect(.kw_scene);
                    _ = try self.old_scene_colon(OLD_TRANSITION_COLON);
                    const target_scene = try self.parse_name();
                    try ast.initial_stmts.append(.{ .transition_scene = .{ .target_scene = target_scene, .mark = try self.transition_mark(), .line = transition_line, .col = transition_col } });
                },
                .kw_choice => {
                    var choices = std.array_list.Managed(DialogueChoice).init(self.allocator);
                    while (self.current.tag == .kw_choice) {
                        const choice_line: u32 = @intCast(self.current.line);
                        try self.advance(); // consume 'choice'
                        const text = if (self.current.tag == .string_literal)
                            (try self.expect(.string_literal)).slice
                        else
                            try self.parse_name();
                        var guard: ?Expr = null;
                        if (self.current.tag == .kw_if) {
                            try self.advance();
                            guard = try self.parse_expr();
                        }
                        var where_patterns = std.array_list.Managed(FactPattern).init(self.allocator);
                        if (self.current.tag == .kw_where) {
                            try self.advance();
                            try self.parse_where_clauses(&where_patterns, false);
                        }
                        const window = try self.parse_choice_window(choice_line);
                        _ = try self.expect(.colon);
                        _ = try self.expect(.indent);
                        const body = try self.parse_stmt_list();
                        _ = try self.expect(.dedent);
                        try choices.append(.{
                            .text = text,
                            .guard = guard,
                            .where_patterns = try where_patterns.toOwnedSlice(),
                            .from = window.from,
                            .take = window.take,
                            .body = body,
                            .line = choice_line,
                        });
                    }
                    try ast.initial_stmts.append(.{ .choice_block = try choices.toOwnedSlice() });
                },
                .kw_draft => {
                    const decl = try self.parse_draft_decl(ast.drafts.items);
                    try ast.drafts.append(decl);
                    try ast.entities.append(decl.name);
                    if (decl.reverse_name) |rn| try ast.entities.append(rn);
                },
                .kw_weave => {
                    return self.set_error("'weave' must appear inside a routine, cue, or rule body; it needs a caster", .{});
                },
                .kw_society => try ast.societies.append(try self.parse_society_decl()),
                .kw_duel => try ast.duels.append(try self.parse_duel_decl()),
                .kw_degradation => try ast.degradations.append(try self.parse_degradation_decl()),
                .kw_path => try ast.paths.append(try self.parse_path_decl()),
                .kw_command => {
                    try self.advance();
                    const cue = (try self.expect(.identifier)).slice;
                    _ = try self.expect(.colon);
                    // One phrase, or several separated by commas, each its own frame (D-210).
                    while (true) {
                        const phrase = self.current;
                        const text = (try self.expect(.string_literal)).slice;
                        _ = command_mod.parse_frame(cue, text) catch
                            return self.set_error("command '{s}' frame \"{s}\" must start with a lowercase word, use at most two <thing> slots, and never put two slots together", .{ cue, text });
                        try ast.commands.append(.{ .cue = cue, .text = text });
                        try self.count_item(.commands, ast.commands.items.len, phrase);
                        if (self.current.tag != .comma) break;
                        try self.advance();
                    }
                },
                .kw_score => {
                    const decl = try self.parse_score_decl();
                    for (ast.scores.items) |prior| {
                        if (std.mem.eql(u8, prior.name, decl.name)) return self.set_error("score '{s}' is declared twice", .{decl.name});
                        for (prior.scenes) |ps| for (decl.scenes) |ds| {
                            if (std.mem.eql(u8, ps, ds)) return self.set_error("scene '{s}' already plays score '{s}'", .{ ds, prior.name });
                        };
                    }
                    try ast.scores.append(decl);
                },
                .kw_play, .kw_stop => try ast.initial_stmts.append(try self.parse_music_stmt()),
                .kw_alias => {
                    try self.advance();
                    const entity = (try self.expect(.identifier)).slice;
                    _ = try self.expect(.colon);
                    var phrases = std.array_list.Managed([]const u8).init(self.allocator);
                    while (true) {
                        const phrase = (try self.expect(.string_literal)).slice;
                        if (phrase.len == 0) return self.set_error("alias for '{s}' has an empty phrase", .{entity});
                        try phrases.append(phrase);
                        if (self.current.tag != .comma) break;
                        try self.advance();
                    }
                    if (phrases.items.len > command_mod.MAX_ALIAS_PHRASES)
                        return self.set_error("alias for '{s}' has more than {d} phrases", .{ entity, command_mod.MAX_ALIAS_PHRASES });
                    try ast.aliases.append(.{ .entity = entity, .phrases = try phrases.toOwnedSlice() });
                },
                .kw_agenda => {
                    const decl = try self.parse_agenda_decl();
                    for (ast.agendas.items) |prior| {
                        if (std.mem.eql(u8, prior.name, decl.name)) return self.set_error("agenda '{s}' is declared twice", .{decl.name});
                    }
                    try ast.agendas.append(decl);
                },
                .kw_goal => {
                    try self.count_item(.goals, ast.goals.items.len + 1, self.current);
                    const decl = try self.parse_goal_decl();
                    for (ast.goals.items) |prior| {
                        if (std.mem.eql(u8, prior.name, decl.name)) return self.set_error("goal '{s}' is declared twice", .{decl.name});
                    }
                    try ast.goals.append(decl);
                },
                .kw_spellbook => {
                    const decl = try self.parse_spellbook_decl();
                    for (ast.spellbooks.items) |prior| {
                        if (std.mem.eql(u8, prior.name, decl.name)) return self.set_error("spellbook '{s}' is declared twice", .{decl.name});
                    }
                    try ast.spellbooks.append(decl);
                },
                .kw_decision => {
                    try self.count_item(.decisions, ast.decisions.items.len + 1, self.current);
                    const decision_line: u32 = @intCast(self.current.line);
                    var decl = try self.parse_decision_decl();
                    decl.line = decision_line;
                    decl.end_line = self.last_line;
                    for (ast.decisions.items) |prior| {
                        if (std.mem.eql(u8, prior.name, decl.name)) return self.set_error("decision '{s}' is declared twice", .{decl.name});
                    }
                    try ast.decisions.append(decl);
                },
                .kw_dilemma => {
                    try self.count_item(.dilemmas, ast.dilemmas.items.len + 1, self.current);
                    const dilemma_line: u32 = @intCast(self.current.line);
                    var decl = try self.parse_dilemma_decl();
                    decl.line = dilemma_line;
                    decl.end_line = self.last_line;
                    for (ast.dilemmas.items) |prior| {
                        if (std.mem.eql(u8, prior.name, decl.name)) return self.set_error("dilemma '{s}' is declared twice", .{decl.name});
                    }
                    try ast.dilemmas.append(decl);
                },
                .kw_axis => {
                    try self.count_item(.axes, ast.axes.items.len + 1, self.current);
                    const decl = try self.parse_axis_decl();
                    for (ast.axes.items) |prior| {
                        if (std.mem.eql(u8, prior.name, decl.name)) return self.set_error("axis '{s}' is declared twice", .{decl.name});
                    }
                    try ast.axes.append(decl);
                },
                .kw_grid => {
                    const decl = try self.parse_grid_decl();
                    for (ast.grids.items) |prior| {
                        if (std.mem.eql(u8, prior.name, decl.name)) return self.set_error("grid '{s}' is declared twice", .{decl.name});
                        if (std.mem.eql(u8, prior.room, decl.room)) return self.set_error("room '{s}' already has grid '{s}'", .{ decl.room, prior.name });
                    }
                    try ast.grids.append(decl);
                },
                .kw_routine => try ast.routines.append(try self.parse_routine_decl()),
                .kw_on => {
                    const handler_line: u32 = @intCast(self.current.line);
                    try self.advance(); // consume 'on'
                    // `on enter <Scene>:` and `on leave <Scene>:` (D-216): cue handlers for the
                    // engine's `EntersScene` and `LeavesScene` cues, the scene their one argument.
                    if (self.current.tag == .identifier and self.current.line == handler_line and
                        (std.mem.eql(u8, self.current.slice, "enter") or std.mem.eql(u8, self.current.slice, "leave")))
                    {
                        const cue_name: []const u8 = if (std.mem.eql(u8, self.current.slice, "enter")) SCENE_ENTER_CUE else SCENE_LEAVE_CUE;
                        try self.advance();
                        const scene = try self.parse_name();
                        _ = try self.expect(.colon);
                        _ = try self.expect(.indent);
                        const body = try self.parse_stmt_list();
                        _ = try self.expect(.dedent);
                        const params = try self.allocator.alloc([]const u8, 1);
                        params[0] = scene;
                        try ast.cue_handlers.append(.{
                            .cue_name = cue_name,
                            .params = params,
                            .where_patterns = &.{},
                            .body = body,
                            .line = handler_line,
                        });
                        continue;
                    }
                    _ = try self.expect(.kw_cue);
                    const cue_name = (try self.expect(.identifier)).slice;
                    _ = try self.expect(.lparen);
                    var params = std.array_list.Managed([]const u8).init(self.allocator);
                    while (self.current.tag != .rparen and self.current.tag != .eof) {
                        try params.append(self.current.slice);
                        try self.advance();
                        if (self.current.tag == .comma) try self.advance();
                    }
                    if (params.items.len == 0) {
                        return self.set_error("a cue handler needs an actor parameter", .{});
                    }
                    _ = try self.expect(.rparen);

                    var where_patterns = std.array_list.Managed(FactPattern).init(self.allocator);
                    if (self.current.tag == .kw_where) {
                        try self.advance();
                        try self.parse_where_clauses(&where_patterns, true);
                    }

                    _ = try self.expect(.colon);
                    _ = try self.expect(.indent);
                    const body = try self.parse_stmt_list();
                    _ = try self.expect(.dedent);

                    try ast.cue_handlers.append(.{
                        .cue_name = cue_name,
                        .params = try params.toOwnedSlice(),
                        .where_patterns = try where_patterns.toOwnedSlice(),
                        .body = body,
                        .line = handler_line,
                    });
                },
                .kw_verb => {
                    const verb_line: u32 = @intCast(self.current.line);
                    try self.removed(self.current, "BeSpoke 2.0 removed 'verb' handlers; write 'on cue'");
                    const verb_at = self.offset_of(self.current);
                    try self.edit(verb_at, verb_at + self.current.slice.len, "on cue", true);
                    try self.advance(); // consume 'verb' (P7-02, D-009)
                    const verb_name = (try self.expect(.identifier)).slice;
                    _ = try self.expect(.lparen);
                    var params = std.array_list.Managed([]const u8).init(self.allocator);
                    while (self.current.tag != .rparen and self.current.tag != .eof) {
                        try params.append(self.current.slice);
                        try self.advance();
                        if (self.current.tag == .comma) try self.advance();
                    }
                    if (params.items.len == 0) {
                        return self.set_error("a cue handler needs an actor parameter", .{});
                    }
                    _ = try self.expect(.rparen);

                    var where_patterns = std.array_list.Managed(FactPattern).init(self.allocator);
                    if (self.current.tag == .kw_where) {
                        try self.advance();
                        try self.parse_where_clauses(&where_patterns, true);
                    }

                    _ = try self.expect(.colon);
                    _ = try self.expect(.indent);
                    const body = try self.parse_stmt_list();
                    _ = try self.expect(.dedent);

                    try ast.cue_handlers.append(.{
                        .cue_name = verb_name,
                        .params = try params.toOwnedSlice(),
                        .where_patterns = try where_patterns.toOwnedSlice(),
                        .body = body,
                        .line = verb_line,
                    });
                },
                .kw_when => {
                    try self.advance();
                    var edge: WhenEdge = .rising;
                    // `when each` (D-170): `each` is matched by text before a name on the same
                    // line, since a capitalised relation could never be spelled `each`.
                    var each_tok: ?Token = null;
                    if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "each")) {
                        each_tok = self.current;
                        try self.advance();
                    }
                    if (self.current.tag == .kw_currently) {
                        try self.removed(self.current, "BeSpoke 2.0 removed 'currently'; write 'when X is Y'");
                        try self.edit_out(self.current);
                        try self.advance();
                    }
                    var trigger_patterns = std.array_list.Managed(FactPattern).init(self.allocator);

                    if (self.current.tag == .identifier) {
                        const first_name = try self.parse_name();
                        if (self.current.tag == .kw_forgets) {
                            try self.advance();
                            const rel_name = try self.parse_name();
                            edge = .on_expire;
                            var pat_args = try self.allocator.alloc([]const u8, 2);
                            pat_args[0] = first_name;
                            pat_args[1] = "_";
                            try trigger_patterns.append(.{
                                .relation = rel_name,
                                .args = pat_args,
                            });
                        } else if (self.current.tag == .kw_arrives) {
                            try self.advance();
                            // `at` stays an ordinary word so names may still contain it.
                            if (self.current.tag != .identifier or !std.mem.eql(u8, self.current.slice, "at")) {
                                return self.set_error("expected 'at' after 'arrives', found '{s}'", .{self.current.slice});
                            }
                            try self.advance();
                            const mark_tok = self.current;
                            const mark_name = try self.parse_name();
                            try self.arrival_refs.append(.{ .mark = mark_name, .line = mark_tok.opening_line(), .column = mark_tok.col });
                            edge = .on_arrive;
                            var pat_args = try self.allocator.alloc([]const u8, 2);
                            pat_args[0] = first_name;
                            pat_args[1] = mark_name;
                            try trigger_patterns.append(.{
                                .relation = ARRIVES_RELATION,
                                .args = pat_args,
                            });
                        } else if (self.current.tag == .kw_stops) {
                            try self.advance();
                            if (self.current.tag == .kw_being) {
                                try self.removed(self.current, "BeSpoke 2.0 removed 'being'; write 'when X stops Y'");
                                try self.edit_out(self.current);
                                try self.advance();
                            }
                            const state_name = try self.state_word(try self.parse_name());
                            edge = .falling;
                            var pat_args = try self.allocator.alloc([]const u8, 1);
                            pat_args[0] = first_name;
                            try trigger_patterns.append(.{
                                .relation = state_name,
                                .args = pat_args,
                            });
                        } else if (self.current.tag == .kw_is or self.current.tag == .kw_are) {
                            try self.advance();
                            const state_name = try self.state_word(try self.parse_name());
                            edge = .rising;
                            var pat_args = try self.allocator.alloc([]const u8, 1);
                            pat_args[0] = first_name;
                            try trigger_patterns.append(.{
                                .relation = state_name,
                                .args = pat_args,
                            });
                        } else if (self.current.tag == .lparen or self.current.tag == .lbracket) {
                            const pat = try self.finish_fact_pattern(first_name);
                            try trigger_patterns.append(pat);
                            if (self.current.tag == .kw_and or self.current.tag == .comma or self.current.tag == .kw_or) {
                                _ = trigger_patterns.pop();
                                try self.finish_where_clauses(&trigger_patterns, pat);
                            }
                        } else {
                            var pat_args = try self.allocator.alloc([]const u8, 1);
                            pat_args[0] = first_name;
                            try trigger_patterns.append(.{
                                .relation = first_name,
                                .args = pat_args,
                            });
                        }
                    } else {
                        try self.parse_where_clauses(&trigger_patterns, true);
                    }

                    if (each_tok) |tok| {
                        if (edge == .on_arrive) return self.error_at(tok, "'when each' cannot follow 'arrives at' (D-325)", .{});
                        for (trigger_patterns.items) |pat| if (pat.group != 0) {
                            return self.error_at(tok, "'when each' cannot take 'or': a row matching two branches would count twice; write one rule per branch (D-349)", .{});
                        };
                    }
                    if (self.current.tag == .kw_or or self.current.tag == .kw_and) {
                        return self.set_error("'is', 'stops', 'forgets', and 'arrives at' take one condition; 'and' and 'or' join facts such as 'when Lit(Lamp) or Lit(Torch):' (D-349)", .{});
                    }
                    _ = try self.expect(.colon);
                    _ = try self.expect(.indent);
                    const body = try self.parse_stmt_list();
                    _ = try self.expect(.dedent);

                    try ast.when_rules.append(.{
                        .each = each_tok != null,
                        .edge = edge,
                        .trigger_patterns = try trigger_patterns.toOwnedSlice(),
                        .body = body,
                    });
                },
                .kw_scene => {
                    const scene_line: u32 = @intCast(self.current.line);
                    try self.advance();
                    const old_heading = try self.old_scene_colon("BeSpoke 2.0 removed 'scene: Name'; write 'scene Name:'");
                    const name = try self.parse_name();
                    if (old_heading and self.current.tag != .colon) try self.edit(self.last_end, self.last_end, ":", false);
                    if (self.current.tag == .colon) try self.advance();
                    // `scene Reliquary: "Sunken Reliquary"`: the name players read is part of
                    // the scene's header (D-216), stored as a `name` line would store it.
                    if (self.current.tag == .string_literal and self.current.line == scene_line) {
                        const shown = self.current;
                        const text = try self.take_one_row("a name");
                        if (text.len == 0) return self.error_at(shown, "scene '{s}' needs a name to show, or no quotes at all", .{name});
                        for (ast.display_names.items) |prior| {
                            if (std.mem.eql(u8, prior.entity, name)) return self.error_at(shown, "'{s}' is named twice", .{name});
                        }
                        try ast.display_names.append(self.allocator, .{ .entity = name, .text = text, .line = scene_line, .header = true });
                    }
                    try ast.scenes.append(name);
                    try ast.entities.append(name);
                    var def = SceneDef.init(self.allocator, name);
                    def.line = scene_line;
                    def.end_line = scene_line;
                    try ast.scene_defs.append(def);
                },
                .kw_cast => {
                    try self.advance();
                    if (self.current.tag == .colon) try self.advance();
                    while (true) {
                        const name_line: u32 = @intCast(self.current.line);
                        const name = try self.parse_name();
                        try ast.cast.append(name);
                        try ast.entities.append(name);
                        if (ast.scene_defs.items.len > 0) {
                            const sd = &ast.scene_defs.items[ast.scene_defs.items.len - 1];
                            try sd.cast.append(name);
                            sd.end_line = @max(sd.end_line, name_line);
                        }
                        if (self.current.tag == .comma) {
                            try self.advance();
                        } else break;
                    }
                },
                .kw_props => {
                    try self.advance();
                    if (self.current.tag == .colon) try self.advance();
                    while (true) {
                        const name_line: u32 = @intCast(self.current.line);
                        const name = try self.parse_name();
                        try ast.props.append(name);
                        try ast.entities.append(name);
                        if (ast.scene_defs.items.len > 0) {
                            const sd = &ast.scene_defs.items[ast.scene_defs.items.len - 1];
                            try sd.props.append(name);
                            sd.end_line = @max(sd.end_line, name_line);
                        }
                        if (self.current.tag == .comma) {
                            try self.advance();
                        } else break;
                    }
                },
                .kw_marks => {
                    try self.advance();
                    if (self.current.tag == .colon) try self.advance();
                    while (true) {
                        const name_line: u32 = @intCast(self.current.line);
                        const name = try self.parse_name();
                        try ast.marks.append(name);
                        try ast.entities.append(name);
                        if (ast.scene_defs.items.len > 0) {
                            const sd = &ast.scene_defs.items[ast.scene_defs.items.len - 1];
                            try sd.marks.append(name);
                            sd.end_line = @max(sd.end_line, name_line);
                        }
                        if (self.current.tag == .comma) {
                            try self.advance();
                        } else break;
                    }
                },
                .kw_during => {
                    try self.advance();
                    const name_line = self.current.line;
                    const name_column = self.current.col;
                    const name = try self.parse_name();
                    _ = try self.expect(.colon);
                    _ = try self.expect(.indent);
                    const body = try self.parse_stmt_list();
                    _ = try self.expect(.dedent);
                    try ast.routines.append(.{
                        .name = name,
                        .entity = name,
                        .body = body,
                        .line = name_line,
                        .column = name_column,
                    });
                },
                .kw_now => {
                    const stmt = try self.parse_now_stmt();
                    try ast.initial_stmts.append(stmt);
                },
                .identifier => {
                    const start = self.current;
                    try self.advance();
                    // Art lines are matched by text and the token after them, so `image`,
                    // `palette`, `sprite`, and `backdrop` stay usable as names (P46-03).
                    if (try self.art_declaration(&ast, start)) continue;
                    // `name Thing: "text"` and `phrase Key: "text"` (P48-09, D-179). Matched by
                    // text and the tokens after them, so both stay usable as names.
                    if (std.mem.eql(u8, start.slice, "name") and self.current.line == start.line and
                        (self.current.tag == .identifier or self.current.tag == .string_literal))
                    {
                        const thing = self.current;
                        const entity = try self.parse_name();
                        _ = try self.expect(.colon);
                        const text = try self.take_one_row("a name");
                        if (text.len == 0) return self.error_at(thing, "'{s}' needs a name to show, such as name {s}: \"...\"", .{ entity, entity });
                        for (ast.display_names.items) |prior| {
                            if (std.mem.eql(u8, prior.entity, entity)) return self.error_at(thing, "'{s}' is named twice", .{entity});
                        }
                        try ast.display_names.append(self.allocator, .{ .entity = entity, .text = text, .line = @intCast(start.line) });
                        continue;
                    }
                    // `kept relation ...` and `profile "<key>"` (P74-09, D-360), matched by the
                    // token after them, so both words stay usable names.
                    if (std.mem.eql(u8, start.slice, "kept") and self.current.line == start.line and
                        (self.current.tag == .kw_relation or self.current.tag == .kw_property))
                    {
                        try ast.relations.append(try self.parse_relation_decl(true));
                        continue;
                    }
                    if (std.mem.eql(u8, start.slice, "profile") and self.current.line == start.line and self.current.tag == .string_literal) {
                        const tok = try self.expect(.string_literal);
                        if (ast.profile != null) return self.error_at(start, "the profile is named twice", .{});
                        // The key becomes a file name and a browser storage key, so it holds no
                        // dot or slash that could leave the saves folder.
                        const ok = tok.slice.len >= 1 and tok.slice.len <= MAX_PROFILE_KEY and for (tok.slice) |c| {
                            if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) break false;
                        } else true;
                        if (!ok) return self.error_at(tok, "a profile key is 1 to {d} letters, digits, '-', or '_', such as profile \"trs\"", .{MAX_PROFILE_KEY});
                        ast.profile = .{ .entity = "", .text = tok.slice, .line = @intCast(start.line) };
                        continue;
                    }
                    // `player <Name> [unseen]` (P50-14, D-214; D-375), matched like `name`, so `player`
                    // stays a usable name. `unseen` is the text, so the AST needs no new field.
                    if (std.mem.eql(u8, start.slice, "player") and self.current.line == start.line and
                        (self.current.tag == .identifier or self.current.tag == .string_literal))
                    {
                        var who = try self.parse_name();
                        if (ast.player != null) return self.error_at(start, "the player is named twice", .{});
                        // An unquoted name runs to the line's end, so a closing `unseen` word is
                        // taken back off it; after a quoted name it is the next token.
                        var unseen = false;
                        if (std.mem.endsWith(u8, who, " unseen")) {
                            unseen = true;
                            who = who[0 .. who.len - " unseen".len];
                        } else if (self.current.line == start.line and self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "unseen")) {
                            unseen = true;
                            try self.advance();
                        }
                        if (self.current.line == start.line and self.current.tag != .eof) return self.error_at(start, "'player {s}' takes only 'unseen' after the name", .{who});
                        ast.player = .{ .entity = who, .text = if (unseen) "unseen" else "", .line = @intCast(start.line) };
                        continue;
                    }
                    // `speed <Actor> <N>` (P50-07, D-215).
                    if (std.mem.eql(u8, start.slice, "speed") and self.current.line == start.line and
                        (self.current.tag == .identifier or self.current.tag == .string_literal))
                    {
                        // One word or a quoted name: an unquoted name would run on into the number.
                        const who = if (self.current.tag == .string_literal) (try self.expect(.string_literal)).slice else (try self.expect(.identifier)).slice;
                        if (self.current.tag != .number or self.current.line != start.line) return self.error_at(start, "speed '{s}' expects a whole number, such as 'speed {s} 10'", .{ who, who });
                        const n = try self.take_u32();
                        if (n < 1 or n > MAX_SPEED) return self.error_at(start, "speed '{s}' is {d}; a walking speed is 1 to {d} (the standard is 10)", .{ who, n, MAX_SPEED });
                        for (ast.speeds.items) |prior| if (std.mem.eql(u8, prior.actor, who)) return self.error_at(start, "'{s}' has two speeds", .{who});
                        try ast.speeds.append(self.allocator, .{ .actor = who, .speed = n, .line = @intCast(start.line) });
                        continue;
                    }
                    // `party <Name>, <Name>...` (P50-25, D-222), matched like `player`.
                    if (std.mem.eql(u8, start.slice, "party") and self.current.line == start.line and
                        (self.current.tag == .identifier or self.current.tag == .string_literal))
                    {
                        if (ast.party.items.len > 0) return self.error_at(start, "the party is named twice", .{});
                        while (true) {
                            const who = try self.parse_name();
                            for (ast.party.items) |prior| if (std.mem.eql(u8, prior, who)) return self.error_at(start, "'{s}' is in the party twice", .{who});
                            if (ast.party.items.len == MAX_PARTY) return self.error_at(start, "a party has at most {d} members", .{MAX_PARTY});
                            try ast.party.append(self.allocator, who);
                            if (self.current.tag != .comma or self.current.line != start.line) break;
                            try self.advance();
                        }
                        if (ast.party.items.len < 2) return self.error_at(start, "a party has at least two members; one is the player", .{});
                        ast.party_line = @intCast(start.line);
                        continue;
                    }
                    // `respond <Prop>:` (P59-02, D-272), matched by the name and colon after it.
                    if (try self.take_respond_decl(&ast, start)) continue;
                    // `region <Name>: <Room>, <Room>` (P59-03, D-273), matched like `respond`.
                    if (try self.take_region_decl(&ast, start)) continue;
                    // `branch <Name>:` (P50-13, D-235), matched by the colon after the name, so
                    // `branch` stays a usable name.
                    if (try self.take_branch_decl(&ast, start)) continue;
                    // `verbset <Name>:` (P68-01, D-319), matched by the colon after the name, so
                    // `verbset` stays a usable name.
                    if (try self.take_verbset_decl(&ast, start)) continue;
                    // `text <Name>:` (P73-03, D-338), matched by the colon after the name, so
                    // `text` stays a usable name.
                    if (try self.take_text_decl(&ast, start)) continue;
                    // `portrait <Speaker>: <Look>` (P73-08, D-346), matched by the colon after the
                    // name, so `portrait` stays a usable name.
                    if (try self.take_portrait_decl(&ast, start)) continue;
                    if (try self.take_top_setting(&ast, start)) continue;
                    // `instrument <Name> fm:` (P53-04, D-257), matched contextually so `instrument`
                    // stays a usable identifier.
                    if (try self.take_instrument_decl(&ast, start)) continue;
                    // `open branch <Name>` at the top level opens it as the game starts.
                    if (try self.take_open_branch(start)) |stmt| {
                        try ast.initial_stmts.append(stmt);
                        continue;
                    }
                    // `button <Cue>: "<Label>" [key <K>] [waits]` (P50-24, D-221; `waits` P74-26,
                    // D-373), matched like `speed`, so `button` stays a usable name.
                    if (std.mem.eql(u8, start.slice, "button") and self.current.line == start.line and self.current.tag == .identifier) {
                        const cue = (try self.expect(.identifier)).slice;
                        if (self.current.tag != .colon) return self.error_at(start, "button '{s}' needs a label, such as 'button {s}: \"Open\"'", .{ cue, cue });
                        try self.advance();
                        if (self.current.tag != .string_literal) return self.error_at(start, "button '{s}' needs a label in quotes", .{cue});
                        const label = try self.take_one_row("a button label");
                        if (label.len == 0 or label.len > command_mod.MAX_BUTTON_LABEL) return self.error_at(start, "button '{s}' label is {d} characters; a label is 1 to {d}", .{ cue, label.len, command_mod.MAX_BUTTON_LABEL });
                        var key: u8 = 0;
                        if (self.current.line == start.line and self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "key")) {
                            try self.advance();
                            const k = self.current;
                            if (k.line != start.line or k.tag != .identifier or k.slice.len != 1) return self.error_at(start, "button '{s}' key is one letter, such as 'key P'", .{cue});
                            key = std.ascii.toUpper(k.slice[0]);
                            if (!command_mod.ButtonDecl.valid_key(key)) return self.error_at(start, "button '{s}' cannot take the key {c}: H, I, N, R, and S belong to the page", .{ cue, key });
                            try self.advance();
                        }
                        var waits = false;
                        if (self.current.line == start.line and self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "waits")) {
                            waits = true;
                            try self.advance();
                        }
                        if (self.current.line == start.line and self.current.tag != .eof) return self.error_at(start, "button '{s}' takes a label, then 'key <K>', then 'waits'; nothing else", .{cue});
                        if (ast.buttons.items.len == command_mod.MAX_BUTTONS) return self.error_at(start, "a script has at most {d} buttons", .{command_mod.MAX_BUTTONS});
                        for (ast.buttons.items) |prior| {
                            if (std.mem.eql(u8, prior.cue, cue)) return self.error_at(start, "button '{s}' is declared twice", .{cue});
                            if (key != 0 and prior.key == key) return self.error_at(start, "buttons '{s}' and '{s}' share the key {c}", .{ prior.cue, cue, key });
                        }
                        try ast.buttons.append(self.allocator, .{ .cue = cue, .label = label, .key = key, .waits = waits });
                        continue;
                    }
                    if (std.mem.eql(u8, start.slice, "phrase") and self.current.line == start.line and self.current.tag == .identifier) {
                        const key_tok = self.current;
                        try self.advance();
                        _ = try self.expect(.colon);
                        const text_tok = self.current;
                        const text = (try self.expect(.string_literal)).slice;
                        const key = phrase_mod.find(key_tok.slice) orelse {
                            var hints = Suggestions{};
                            for (phrase_mod.ENTRIES) |entry| hints.consider(key_tok.slice, entry.name);
                            self.suggestion = hints.result();
                            return self.error_at(key_tok, "the engine has no phrase '{s}'", .{key_tok.slice});
                        };
                        if (text.len == 0 and phrase_mod.needs_text(key))
                            return self.error_at(text_tok, "phrase '{s}' needs some text, or a player could not leave the menu or the opening card", .{key_tok.slice});
                        phrase_mod.validate(key, text) catch |err| return switch (err) {
                            error.UnknownPhraseSlot => self.error_at(text_tok, "phrase '{s}' can use only the placeholders in \"{s}\"", .{ key_tok.slice, phrase_mod.entry(key).english }),
                            else => self.error_at(text_tok, "a '{{' in phrase '{s}' has no closing '}}'", .{key_tok.slice}),
                        };
                        for (ast.phrases.items) |prior| {
                            if (std.mem.eql(u8, prior.key, key_tok.slice)) return self.error_at(key_tok, "phrase '{s}' is given twice", .{key_tok.slice});
                        }
                        try ast.phrases.append(self.allocator, .{ .key = key_tok.slice, .text = text });
                        continue;
                    }
                    // `limit <name> N` raises a sanity ceiling (P48-13, D-183). One word, matched
                    // by text with a name after it, so `limit` stays usable elsewhere.
                    if (std.mem.eql(u8, start.slice, "limit") and self.current.tag == .identifier and self.current.line == start.line) {
                        try self.parse_limit(start);
                        continue;
                    }
                    // `clock: turns` or `clock: realtime` (P48-22, D-188). A plain word before a
                    // colon, so `clock` stays usable as a name elsewhere.
                    if (std.mem.eql(u8, start.slice, "clock") and self.current.tag == .colon and self.current.line == start.line) {
                        try self.advance();
                        const which = self.current;
                        if (which.tag != .identifier or which.line != start.line or
                            !(std.mem.eql(u8, which.slice, "turns") or std.mem.eql(u8, which.slice, "realtime")))
                            return self.error_at(which, "'clock:' is 'turns' or 'realtime'", .{});
                        try self.advance();
                        if (ast.turn_clock != null) return self.error_at(start, "a game has one clock; 'clock:' is declared twice", .{});
                        ast.turn_clock = std.mem.eql(u8, which.slice, "turns");
                        continue;
                    }
                    // `speech: click`, `speech: timed`, or `speech: log` (P72-03, D-332). A plain
                    // word before a colon, so `speech` stays usable as a name elsewhere.
                    if (std.mem.eql(u8, start.slice, "speech") and self.current.tag == .colon and self.current.line == start.line) {
                        try self.advance();
                        const which = self.current;
                        const mode: ?SpeechMode = if (which.tag != .identifier or which.line != start.line) null else std.meta.stringToEnum(SpeechMode, which.slice);
                        if (mode == null) return self.error_at(which, "'speech:' is 'click', 'timed', 'above', or 'log'", .{});
                        try self.advance();
                        if (ast.speech != null) return self.error_at(start, "a game has one speech style; 'speech:' is declared twice", .{});
                        ast.speech = mode;
                        continue;
                    }
                    // `cards: centred` or `cards: bottom` (P74-30, D-376), a plain word before a colon
                    // as `speech` is, so `cards` stays usable as a name.
                    if (std.mem.eql(u8, start.slice, "cards") and self.current.tag == .colon and self.current.line == start.line) {
                        try self.advance();
                        const which = self.current;
                        const centred: ?bool = if (which.tag != .identifier or which.line != start.line) null else if (std.mem.eql(u8, which.slice, "centred")) true else if (std.mem.eql(u8, which.slice, "bottom")) false else null;
                        if (centred == null) return self.error_at(which, "'cards:' is 'centred' or 'bottom'", .{});
                        try self.advance();
                        if (ast.cards_centred != null) return self.error_at(start, "'cards:' is declared twice", .{});
                        ast.cards_centred = centred;
                        continue;
                    }
                    // `log: fades` or `log: stays` (P74-29, D-379), matched as `cards` is.
                    if (std.mem.eql(u8, start.slice, "log") and self.current.tag == .colon and self.current.line == start.line) {
                        try self.advance();
                        const which = self.current;
                        const fades: ?bool = if (which.tag != .identifier or which.line != start.line) null else if (std.mem.eql(u8, which.slice, "fades")) true else if (std.mem.eql(u8, which.slice, "stays")) false else null;
                        if (fades == null) return self.error_at(which, "'log:' is 'fades' or 'stays'", .{});
                        try self.advance();
                        if (ast.log_fades != null) return self.error_at(start, "'log:' is declared twice", .{});
                        ast.log_fades = fades;
                        ast.log_line = @intCast(start.line);
                        continue;
                    }
                    // `title "Signal 47"` or `title: none` (P76-07, D-390). A plain word before a
                    // string or a colon, so `title` stays usable as a name.
                    if (std.mem.eql(u8, start.slice, "title") and self.current.line == start.line and (self.current.tag == .string_literal or self.current.tag == .colon)) {
                        const off = self.current.tag == .colon;
                        if (off) try self.advance();
                        const value = self.current;
                        if (off and (value.tag != .identifier or value.line != start.line or !std.mem.eql(u8, value.slice, "none")))
                            return self.error_at(value, "a game's title is written title \"Name\"; 'title: none' leaves its opening card out", .{});
                        if (!off) {
                            const columns = std.unicode.utf8CountCodepoints(value.slice) catch value.slice.len;
                            if (std.mem.trim(u8, value.slice, " ").len == 0) return self.error_at(value, "a title needs some text; 'title: none' leaves the opening card out", .{});
                            if (columns > text_limits.TITLE_COLUMNS) return self.error_at(value, "this title is {d} characters; a title is at most {d}", .{ columns, text_limits.TITLE_COLUMNS });
                            if (text_limits.has_break(value.slice)) return self.error_at(value, "a title cannot hold a line break (\\n); the card wraps a long one", .{});
                        }
                        try self.advance();
                        if (ast.title != null) return self.error_at(start, "a game has one title; 'title' is declared twice", .{});
                        ast.title = if (off) "" else value.slice;
                        continue;
                    }
                    // `status: "..."` (P74-19, D-368): at column 1 the game's line; indented, the
                    // line of the scene above it, which may also say `status: none`. A plain word
                    // before a colon, as `speech` is.
                    if (std.mem.eql(u8, start.slice, "status") and self.current.tag == .colon and self.current.line == start.line) {
                        try self.advance();
                        const value = self.current;
                        const off = value.tag == .identifier and std.mem.eql(u8, value.slice, "none");
                        if (value.line != start.line or (value.tag != .string_literal and !off))
                            return self.error_at(value, "'status:' takes a quoted line or 'none'", .{});
                        if (!off and text_limits.has_break(value.slice)) return self.error_at(value, "a status line shows on one row, so it cannot hold a line break (\\n)", .{});
                        try self.advance();
                        const decl = StatusDecl{ .text = if (off) null else value.slice, .line = @intCast(start.line) };
                        if (start.col == 1) {
                            if (off) return self.error_at(value, "'status: none' turns a scene's line off; a game without one declares none", .{});
                            if (ast.status != null) return self.error_at(start, "a game has one status line; 'status:' is declared twice", .{});
                            ast.status = decl;
                        } else {
                            if (ast.scene_defs.items.len == 0) return self.error_at(start, "an indented 'status:' belongs to a scene; put it under a 'scene:' line", .{});
                            const scene = &ast.scene_defs.items[ast.scene_defs.items.len - 1];
                            if (scene.status != null) return self.error_at(start, "scene '{s}' declares a status line twice", .{scene.name});
                            scene.status = decl;
                            scene.end_line = @max(scene.end_line, decl.line);
                        }
                        continue;
                    }
                    // `hearing: room` or `hearing: everywhere` (P73-06, D-343). A plain word before
                    // a colon, as `speech` is.
                    if (std.mem.eql(u8, start.slice, "hearing") and self.current.tag == .colon and self.current.line == start.line) {
                        try self.advance();
                        const which = self.current;
                        const room = which.tag == .identifier and which.line == start.line and std.mem.eql(u8, which.slice, "room");
                        const everywhere = which.tag == .identifier and which.line == start.line and std.mem.eql(u8, which.slice, "everywhere");
                        if (!room and !everywhere) return self.error_at(which, "'hearing:' is 'room' or 'everywhere'", .{});
                        try self.advance();
                        if (ast.hearing_room != null) return self.error_at(start, "a game has one hearing rule; 'hearing:' is declared twice", .{});
                        ast.hearing_room = room;
                        continue;
                    }
                    // `rewinds reroll` (P48-14, D-184): the dice are for variety, so a rewind
                    // keeps them going. Two plain words, so both stay usable as names.
                    if (std.mem.eql(u8, start.slice, "rewinds") and self.current.tag == .identifier and
                        self.current.line == start.line and std.mem.eql(u8, self.current.slice, "reroll"))
                    {
                        try self.advance();
                        if (ast.rewinds_reroll) return self.error_at(start, "'rewinds reroll' is declared twice", .{});
                        ast.rewinds_reroll = true;
                        continue;
                    }
                    // `save version N` names which saves this build can load (P48-08, D-162).
                    // Two words, not keywords, so `save` and `version` stay usable as names.
                    if (std.mem.eql(u8, start.slice, "save") and self.current.tag == .identifier and
                        self.current.line == start.line and std.mem.eql(u8, self.current.slice, "version"))
                    {
                        try self.advance();
                        const number = self.current;
                        if (number.tag != .number or number.line != start.line) return self.error_at(number, "'save version' needs a whole number, such as 'save version 2'", .{});
                        try self.advance();
                        if (ast.save_version != null) return self.error_at(start, "'save version' is declared twice", .{});
                        const value = std.fmt.parseInt(u32, number.slice, 10) catch 0;
                        if (value == 0) return self.error_at(number, "a save version is a whole number from 1", .{});
                        ast.save_version = value;
                        continue;
                    }
                    // `red lines` is two words, not keywords, so `red` stays usable as a name.
                    if (std.mem.eql(u8, start.slice, "red") and self.current.tag == .identifier and
                        self.current.line == start.line and std.mem.eql(u8, self.current.slice, "lines"))
                    {
                        try self.advance();
                        var decl = try self.finish_red_lines();
                        decl.line = @intCast(start.line);
                        for (ast.red_lines.items) |prior| {
                            if (std.mem.eql(u8, prior.actor, decl.actor)) return self.set_error("red lines for '{s}' are declared twice", .{decl.actor});
                        }
                        try ast.red_lines.append(decl);
                        continue;
                    }
                    const ident = try self.finish_name(start);
                    if (self.current.tag == .kw_with) {
                        _ = try self.advance();
                    }
                    if (self.current.tag == .kw_is or self.current.tag == .kw_are) {
                        try self.advance();
                        if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "a")) {
                            try self.advance();
                            if (self.current.tag == .kw_state) {
                                const state_line = self.current.line;
                                try self.advance();
                                try ast.relations.append(.{ .name = try self.state_word(ident), .is_property = false });
                                while (self.current.line == state_line and self.current.tag != .eof) {
                                    try self.advance();
                                }
                                continue;
                            }
                        }
                        const stmt = try self.finish_state_stmt(ident);
                        try ast.initial_stmts.append(stmt);
                    } else {
                        self.suggest_keyword(start.slice, &.{ .kw_entity, .kw_relation, .kw_property, .kw_remember, .kw_transition, .kw_choice, .kw_draft, .kw_society, .kw_duel, .kw_degradation, .kw_path, .kw_command, .kw_score, .kw_play, .kw_stop, .kw_alias, .kw_agenda, .kw_grid, .kw_routine, .kw_on, .kw_when, .kw_scene, .kw_cast, .kw_props, .kw_marks, .kw_now });
                        return self.error_at(start, "unexpected top-level text '{s}'", .{ident});
                    }
                },
                // Scene headings use visual indentation for cast/props/marks, but those lines are
                // still top-level declarations rather than a parser-owned block.
                .indent, .dedent => try self.advance(),
                else => {
                    return self.set_error("unexpected top-level token {s} ('{s}')", .{
                        @tagName(self.current.tag),
                        self.current.slice,
                    });
                },
            }
        }

        // Every woven draft must be declared somewhere in the program (P22-01, D-029).
        // `choose path` names a declared path and `start` a declared routine (D-225).
        for (self.run_refs.items) |ref| {
            const known = switch (ref.kind) {
                .path => for (ast.paths.items) |p| {
                    if (std.mem.eql(u8, p.name, ref.name)) break true;
                } else false,
                .routine => routine_declared(&ast, ref.name),
                .duel => ast.duels.items.len > 0,
                .scene => for (ast.scene_defs.items) |sc| {
                    if (std.mem.eql(u8, sc.name, ref.name)) break true;
                } else false,
                .branch => for (ast.branches.items) |b| {
                    if (std.mem.eql(u8, b.name, ref.name)) break true;
                } else false,
            };
            if (!known) {
                const what = switch (ref.kind) {
                    .path => "choose path names undeclared path",
                    .routine => "start names undeclared routine",
                    .duel => "duel needs a duel block; none starts",
                    .scene => "watch names no scene",
                    .branch => "open branch names undeclared branch",
                };
                const msg = std.fmt.bufPrint(&self.diag_buf, "{s} '{s}'", .{ what, ref.name }) catch what;
                self.diagnostic = .{ .line = ref.line, .column = ref.column, .message = msg };
                return error.UnexpectedToken;
            }
        }

        for (self.weave_refs.items) |ref| {
            if (!draft_declared(ast.drafts.items, ref.draft)) {
                var hints = Suggestions{};
                for (ast.drafts.items) |decl| {
                    hints.consider(ref.draft, decl.name);
                    if (decl.reverse_name) |name| hints.consider(ref.draft, name);
                }
                self.suggestion = hints.result();
                const msg = std.fmt.bufPrint(&self.diag_buf, "{s} of undeclared draft '{s}'", .{
                    switch (ref.kind) {
                        .weave => "weave",
                        .echo => "echo",
                    },
                    ref.draft,
                }) catch "undeclared draft";
                self.diagnostic = .{ .line = ref.line, .column = ref.column, .message = msg };
                return error.UnexpectedToken;
            }
        }

        // Validate constrained random drafts together with all fixed drafts so unsatisfiable
        // note pools fail cleanly at compile time (P69-03, D-329).
        try self.check_draft_pool(ast.drafts.items);

        // Score MML parts are validated after all `instrument` declarations are read, so
        // `instrument <Name> fm:|sid:` can appear before or after `score` (P53-04, P54-04).
        if (self.score_part_checks.items.len > 0) {
            const fm_names = try self.allocator.alloc([]const u8, ast.fm_patches.items.len);
            for (ast.fm_patches.items, 0..) |decl, i| fm_names[i] = decl.name;
            const sid_names = try self.allocator.alloc([]const u8, ast.sid_patches.items.len);
            for (ast.sid_patches.items, 0..) |decl, i| sid_names[i] = decl.name;
            const resolver = mml.InstrumentResolver{ .fm_names = fm_names, .sid_names = sid_names };
            for (self.score_part_checks.items) |check| {
                try self.check_score_part(check.name, check.index, check.tok, resolver);
            }
            // A mark names one score time in every part that holds it (P63-02, D-300).
            for (ast.scores.items) |decl| try self.check_score_marks(decl, ast.scores.items);
        }

        // A played score must be declared somewhere in the program (P28-03, D-062).
        for (self.score_refs.items) |ref| {
            const declared = for (ast.scores.items) |decl| {
                if (std.mem.eql(u8, decl.name, ref.score)) break true;
            } else false;
            if (!declared) {
                var hints = Suggestions{};
                for (ast.scores.items) |decl| hints.consider(ref.score, decl.name);
                self.suggestion = hints.result();
                const msg = std.fmt.bufPrint(&self.diag_buf, "play of undeclared score '{s}'", .{ref.score}) catch "play of undeclared score";
                self.diagnostic = .{ .line = ref.line, .column = ref.column, .message = msg };
                return error.UnexpectedToken;
            }
        }

        // An arrival rule must name a declared mark: an unknown one could never fire (D-036).
        for (self.arrival_refs.items) |ref| {
            if (!mark_declared(&ast, ref.mark)) {
                var hints = Suggestions{};
                for (ast.marks.items) |mark| hints.consider(ref.mark, mark);
                for (ast.scene_defs.items) |scene| {
                    for (scene.marks.items) |mark| hints.consider(ref.mark, mark);
                }
                self.suggestion = hints.result();
                const msg = std.fmt.bufPrint(&self.diag_buf, "arrival at undeclared mark '{s}'", .{ref.mark}) catch "arrival at undeclared mark";
                self.diagnostic = .{ .line = ref.line, .column = ref.column, .message = msg };
                return error.UnexpectedToken;
            }
        }

        // A use with more arguments than its declaration lists stored an object the
        // relation never named (P74-01). Undeclared relations (engine-reserved, state words) are left alone.
        for (self.fact_uses.items) |use| {
            // A cue carries an actor and up to two targets (`fire`, `act`); a fact is
            // (subject, relation, object), and codegen once dropped a third argument unread,
            // so `remember Rel(A, B, C)` stored `Rel(A, B)` (P74-01).
            if (use.cue) continue;
            if (use.third) |tok| {
                return self.error_at(tok, "a fact has a subject and at most one object, but '{s}' is given a third argument '{s}'", .{ use.relation, tok.slice });
            }
            const declared: u8 = for (ast.relations.items) |decl| {
                if (decl.arity > 0 and std.mem.eql(u8, decl.name, use.relation)) break decl.arity;
            } else 0;
            if (declared > 0 and use.count > declared) {
                return self.error_at(use.at, "'{s}' is declared with {d} parameter{s} but given {d} arguments", .{ use.relation, declared, if (declared == 1) "" else "s", use.count });
            }
        }

        try self.check_limits();
        try self.check_player_and_looks(&ast);
        try self.add_self_looks(&ast);
        if (ast.log_fades) |fades| if (fades and (ast.speech orelse .log) != .log)
            return self.error_line(ast.log_line, "'log: fades' needs 'speech: log'; under another speech style the log is already hidden", .{});
        try self.resolve_art(&ast);
        try self.resolve_rooms(&ast);
        try self.resolve_layers(&ast);
        try self.check_spellbook_props(&ast);
        try self.expand_talks(&ast);
        return ast;
    }

    /// `talk <Name>` at `start` (already the current token): returns the statement and consumes
    /// it, or null when `start` is not `talk` followed by a name on its line, leaving the token
    /// stream untouched so `talk` stays usable as a name.
    /// `branch <Name>:` and its lines, with `start` the consumed `branch` (D-235). Returns false,
    /// leaving the tokens alone, when no name and colon follow on its line.
    /// `respond <Prop>:` and its indented `<Cue>[, <Cue>...]: "text"` and `otherwise: "text"`
    /// lines (P59-02, D-272). Matched only when a name and a colon follow on the same line, so
    /// `respond` stays a usable name.
    fn take_respond_decl(self: *Parser, ast: *AST, start: Token) !bool {
        if (!std.mem.eql(u8, start.slice, "respond") or self.current.line != start.line or
            (self.current.tag != .identifier and self.current.tag != .string_literal)) return false;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        const prop = try self.parse_name();
        if (self.current.tag != .colon) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return false;
        }
        try self.advance();
        if (self.current.tag != .indent) return self.error_at(start, "respond '{s}' needs indented lines, such as 'Takes: \"It is bolted down.\"'", .{prop});
        try self.advance();
        for (ast.responses.items) |prior| {
            if (std.mem.eql(u8, prior.entity, prop)) return self.error_at(start, "respond '{s}' is declared twice; give it one table", .{prop});
        }
        const first = ast.responses.items.len;
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const line_tok = self.current;
            var cues: [16][]const u8 = undefined;
            var n: usize = 0;
            while (true) {
                const cue_tok = self.current;
                if (cue_tok.tag != .identifier) return self.error_at(cue_tok, "respond '{s}' lines start with a cue, such as 'Takes:', or 'otherwise:'", .{prop});
                try self.advance();
                if (n == cues.len) return self.error_at(cue_tok, "one respond line names at most {d} cues", .{cues.len});
                cues[n] = if (std.mem.eql(u8, cue_tok.slice, "otherwise")) "" else cue_tok.slice;
                n += 1;
                if (self.current.tag != .comma) break;
                try self.advance();
            }
            if (self.current.tag != .colon) return self.error_at(self.current, "expected ':' and the words '{s}' answers", .{prop});
            try self.advance();
            // `Cue: Speaker: "text"` (D-276): the speaker says it, after the tick, as a handler's
            // `say` would; with no speaker the reply goes straight to the banner or transcript.
            var speaker: []const u8 = "";
            if (self.current.tag == .identifier) {
                const speaker_tok = self.current;
                speaker = speaker_tok.slice;
                try self.advance();
                if (self.current.tag != .colon) return self.error_at(self.current, "expected ':' after speaker '{s}', such as 'LooksAt: {s}: \"...\"'", .{ speaker, speaker });
                try self.advance();
            }
            if (self.current.tag != .string_literal) return self.error_at(self.current, "respond '{s}' needs its answer in quotes", .{prop});
            const text = (try self.expect(.string_literal)).slice;
            if (text.len == 0) return self.error_at(line_tok, "respond '{s}' needs words to say", .{prop});
            for (cues[0..n]) |cue| {
                if (speaker.len > 0 and cue.len == 0) return self.error_at(line_tok, "respond '{s}' otherwise: answers on the banner; give the speaker a cue, such as 'Takes: {s}: \"...\"'", .{ prop, speaker });
                for (ast.responses.items[first..]) |prior| {
                    if (std.mem.eql(u8, prior.cue, cue) and std.mem.eql(u8, prior.speaker, speaker)) {
                        if (speaker.len > 0) return self.error_at(line_tok, "respond '{s}' gives {s} two lines for {s}", .{ prop, speaker, cue });
                        return self.error_at(line_tok, "respond '{s}' answers {s} twice", .{ prop, if (cue.len == 0) "otherwise" else cue });
                    }
                }
                try ast.responses.append(self.allocator, .{ .entity = prop, .cue = cue, .text = text, .line = @intCast(line_tok.line), .speaker = speaker });
                if (speaker.len > 0) try self.add_spoken_response(ast, prop, cue, speaker, text, @intCast(line_tok.line));
            }
        }
        if (self.current.tag == .dedent) try self.advance();
        return true;
    }

    /// The handler a spoken respond line stands for (D-276): `on cue Cue(Speaker, Prop):` with
    /// `say Speaker: "text"`, so a character says it when they act; `Scene` narrating, or the
    /// table's own entity answering, does so for any actor (`Cue(who, Prop)`). It names the
    /// prop, so it wins over the prop's reply table when it fires.
    fn add_spoken_response(self: *Parser, ast: *AST, prop: []const u8, cue: []const u8, speaker: []const u8, text: []const u8, line: u32) !void {
        const params = try self.allocator.alloc([]const u8, 2);
        params[0] = if (std.mem.eql(u8, speaker, "Scene") or std.mem.eql(u8, speaker, prop)) "who" else speaker;
        params[1] = prop;
        const body = try self.allocator.alloc(Stmt, 1);
        body[0] = .{ .say = .{ .speaker = speaker, .text = text, .line = line } };
        try ast.cue_handlers.append(.{ .cue_name = cue, .params = params, .where_patterns = &.{}, .body = body, .line = line });
    }

    /// `region <Name>: <Room>, <Room>...` on one line (P59-03, D-273). Matched only when a name
    /// and a colon follow, so `region` stays a usable name.
    fn take_region_decl(self: *Parser, ast: *AST, start: Token) !bool {
        if (!std.mem.eql(u8, start.slice, "region") or self.current.line != start.line or
            (self.current.tag != .identifier and self.current.tag != .string_literal)) return false;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        const name = try self.parse_name();
        if (self.current.tag != .colon) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return false;
        }
        try self.advance();
        var rooms: std.ArrayListUnmanaged([]const u8) = .empty;
        while (true) {
            if (self.current.line != start.line or (self.current.tag != .identifier and self.current.tag != .string_literal))
                return self.error_at(start, "region '{s}' lists its rooms on the same line, such as 'region {s}: Cellar, Vault'", .{ name, name });
            const room = try self.parse_name();
            for (rooms.items) |prior| if (std.mem.eql(u8, prior, room)) return self.error_at(start, "region '{s}' lists '{s}' twice", .{ name, room });
            if (rooms.items.len == MAX_REGION_ROOMS) return self.error_at(start, "a region holds at most {d} rooms", .{MAX_REGION_ROOMS});
            try rooms.append(self.allocator, room);
            if (self.current.tag != .comma or self.current.line != start.line) break;
            try self.advance();
        }
        for (ast.regions.items) |prior| {
            if (std.mem.eql(u8, prior.name, name)) return self.error_at(start, "region '{s}' is declared twice", .{name});
        }
        try ast.regions.append(self.allocator, .{ .name = name, .rooms = try rooms.toOwnedSlice(self.allocator), .line = @intCast(start.line) });
        return true;
    }

    fn mover_word(word: []const u8) ?MoverKind {
        if (std.mem.eql(u8, word, "wander")) return .wander;
        if (std.mem.eql(u8, word, "follow")) return .follow;
        if (std.mem.eql(u8, word, "chase")) return .chase;
        return null;
    }

    /// True when `start` is the current token and a name (a word or a quoted name) follows it
    /// on the same line; the caller has not yet consumed `start`.
    fn name_follows_on_line(self: *Parser, start: Token) bool {
        if (self.current.tag != .identifier or self.current.slice.ptr != start.slice.ptr) return false;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        defer {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
        }
        self.advance() catch return false;
        return self.current.line == start.line and (self.current.tag == .identifier or self.current.tag == .string_literal);
    }

    /// When the token after `start` is `start`'s current token and one of two words on the same
    /// line, that word; the caller has not yet consumed `start`.
    fn next_word_on_line(self: *Parser, start: Token, a: []const u8, b: []const u8) ?[]const u8 {
        if (self.current.tag != .identifier or self.current.slice.ptr != start.slice.ptr) return null;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        defer {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
        }
        self.advance() catch return null;
        if (self.current.line != start.line) return null;
        // `on` is a keyword; `off` and `over` are words.
        const slice = self.current.slice;
        if (std.mem.eql(u8, slice, a)) return a;
        if (std.mem.eql(u8, slice, b)) return b;
        return null;
    }

    fn take_branch_decl(self: *Parser, ast: *AST, start: Token) !bool {
        if (!std.mem.eql(u8, start.slice, "branch") or self.current.tag != .identifier or self.current.line != start.line) return false;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        const name = self.current.slice;
        try self.advance();
        if (self.current.tag != .colon) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return false;
        }
        try self.advance();
        _ = try self.expect(.indent);
        var decl = BranchDecl{ .name = name, .line = @intCast(start.line) };
        var carry: std.ArrayListUnmanaged(FactPattern) = .empty;
        var keep: std.ArrayListUnmanaged(FactPattern) = .empty;
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const at = self.current;
            const word = self.current.slice;
            try self.advance();
            if (std.mem.eql(u8, word, "for")) {
                decl.receiver = try self.parse_name();
            } else if (std.mem.eql(u8, word, "keystone")) {
                decl.keystone = try self.parse_name();
            } else if (std.mem.eql(u8, word, "converge")) {
                try self.take_word("at");
                decl.scene = try self.take_one_name();
                if (self.current.line != at.line) return self.error_at(at, "branch '{s}' converge needs a scene and a mark, such as 'converge at Hill Crest' (quote a scene of more than one word)", .{name});
                decl.mark = try self.parse_name();
            } else if (std.mem.eql(u8, word, "lasts")) {
                decl.ticks = try self.take_u32();
                try self.take_word("ticks");
                if (decl.ticks == 0) return self.error_at(at, "branch '{s}' lasts at least one tick", .{name});
            } else if (std.mem.eql(u8, word, "carry") or std.mem.eql(u8, word, "keep")) {
                const pattern = try self.parse_fact_pattern();
                const list = if (word[0] == 'c') &carry else &keep;
                if (list.items.len == MAX_BRANCH_FACTS) return self.error_at(at, "branch '{s}' has more than {d} '{s}' lines", .{ name, MAX_BRANCH_FACTS, word });
                if (pattern.args.len == 0 or pattern.args.len > 2) return self.error_at(at, "branch '{s}' '{s}' line needs one or two arguments", .{ name, word });
                if (word[0] == 'c') for (pattern.args) |arg| if (std.mem.eql(u8, arg, "_"))
                    return self.error_at(at, "branch '{s}' carries a whole fact; '_' only matches in a 'keep' line", .{name});
                try list.append(self.allocator, pattern);
            } else return self.error_at(at, "branch '{s}' expects 'for', 'keystone', 'converge', 'lasts', 'carry', or 'keep', found '{s}'", .{ name, word });
        }
        _ = try self.expect(.dedent);
        const missing: ?[]const u8 = if (decl.receiver.len == 0) "for" else if (decl.keystone.len == 0) "keystone" else if (decl.scene.len == 0) "converge" else if (decl.ticks == 0) "lasts" else null;
        if (missing) |line| return self.error_at(start, "branch '{s}' needs a '{s}' line", .{ name, line });
        for (ast.branches.items) |prior| if (std.mem.eql(u8, prior.name, name)) return self.error_at(start, "branch '{s}' is declared twice", .{name});
        if (ast.branches.items.len == MAX_BRANCHES) return self.error_at(start, "a script declares at most {d} branches", .{MAX_BRANCHES});
        decl.carry = try carry.toOwnedSlice(self.allocator);
        decl.keep = try keep.toOwnedSlice(self.allocator);
        try ast.branches.append(self.allocator, decl);
        return true;
    }

    /// `text <Name>:` and its rows, with `start` the consumed `text` (P73-03, D-338): `if
    /// <condition>: "words"` rows, any number, then at most one `else: "words"`, last. Returns
    /// false, leaving the tokens alone, when no name and colon follow on its line.
    /// `narrate "words"` (P73-05, D-340): a `say` by the stage, which hosts show as plain text.
    /// Null, consuming nothing, when `start` is not `narrate` followed by quoted words on its
    /// line, so `narrate is lit` stays a state of a thing called narrate.
    /// `prompt "Body"` or `prompt "Heading": "Body"` (P74-18, D-367). Matched only when a quoted
    /// string follows on the line, so `prompt` stays usable as a name; the next line must be
    /// the first choice of the set the prompt belongs to.
    fn take_prompt(self: *Parser, start: Token) !?Stmt {
        if (!std.mem.eql(u8, start.slice, "prompt") or self.current.slice.ptr != start.slice.ptr) return null;
        if (!self.name_follows_string(start)) return null;
        try self.advance();
        const first = (try self.expect(.string_literal)).slice;
        var stmt: Stmt = .{ .choice_prompt = .{ .body = first, .line = @intCast(start.line) } };
        if (self.current.tag == .colon and self.current.line == start.line) {
            try self.advance();
            stmt.choice_prompt.heading = first;
            stmt.choice_prompt.body = (try self.expect(.string_literal)).slice;
        }
        if (self.current.tag != .kw_choice) return self.error_at(start, "a 'prompt' goes on the line just before its choices", .{});
        return stmt;
    }

    /// Whether a quoted string follows `start` on its line, looked at without consuming it.
    fn name_follows_string(self: *Parser, start: Token) bool {
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        defer {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
        }
        self.advance() catch return false;
        return self.current.tag == .string_literal and self.current.line == start.line;
    }

    fn take_narrate(self: *Parser, start: Token) !?Stmt {
        if (!std.mem.eql(u8, start.slice, "narrate") or self.current.slice.ptr != start.slice.ptr) return null;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        try self.advance();
        if (self.current.tag != .string_literal or self.current.line != start.line) {
            const state = self.current.line == start.line and (self.current.tag == .kw_is or self.current.tag == .kw_are);
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            if (state) return null;
            return self.error_at(start, "'narrate' needs its words in quotes, such as narrate \"The door creaks.\"", .{});
        }
        const text = (try self.expect(.string_literal)).slice;
        return .{ .say = .{ .speaker = STAGE_SPEAKER, .text = text, .line = @intCast(start.line) } };
    }

    /// `show <Thing> as <Look>` is `remember Looks(<Thing>, <Look>)`, and `reset turns` is
    /// `remember ResetTurns(Scene)` (P73-08, D-346): statements for facts a script writes to
    /// change what the engine shows. Matched only in full on one line, so `show` and `reset`
    /// stay usable as names. `start` is the current token.
    fn take_setting_stmt(self: *Parser, start: Token) !?Stmt {
        const is_show = std.mem.eql(u8, start.slice, "show");
        if (!is_show and !std.mem.eql(u8, start.slice, "reset")) return null;
        if (self.current.slice.ptr != start.slice.ptr) return null;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        try self.advance();
        if (try self.finish_setting_stmt(start)) |stmt| return stmt;
        self.lexer.* = save_lexer;
        self.current = save_current;
        self.last_line = save_last;
        return null;
    }

    /// The rest of `show ... as ...` or `reset turns`, with `start` consumed. Null, with the
    /// parser moved, when the line is not one; callers restore it.
    fn finish_setting_stmt(self: *Parser, start: Token) !?Stmt {
        const is_show = std.mem.eql(u8, start.slice, "show");
        if (!is_show and !std.mem.eql(u8, start.slice, "reset")) return null;
        if (!is_show) {
            if (self.current.line == start.line and std.mem.eql(u8, self.current.slice, "turns")) {
                try self.advance();
                const args = try self.allocator.alloc([]const u8, 1);
                args[0] = STAGE_SPEAKER;
                return .{ .remember = .{ .relation = "ResetTurns", .args = args, .ttl_ticks = 0, .line = @intCast(start.line) } };
            }
        } else if (self.current.line == start.line and (self.current.tag == .identifier or self.current.tag == .string_literal)) {
            const thing = self.current.slice;
            try self.advance();
            if (self.current.line == start.line and std.mem.eql(u8, self.current.slice, "as")) {
                try self.advance();
                if (self.current.tag != .identifier or self.current.line != start.line)
                    return self.error_at(self.current, "'show {s} as' needs a look's name, such as show {s} as Lit", .{ thing, thing });
                const look = self.current.slice;
                try self.advance();
                const args = try self.allocator.alloc([]const u8, 2);
                args[0] = thing;
                args[1] = look;
                return .{ .remember = .{ .relation = "Looks", .args = args, .ttl_ticks = 0, .line = @intCast(start.line) } };
            }
        }
        return null;
    }

    /// A top-level `show <Thing> as <Look>` or `reset turns`: a starting fact, as a top-level
    /// `remember` is (D-346). `start` is consumed.
    fn take_top_setting(self: *Parser, ast: *AST, start: Token) !bool {
        if (!std.mem.eql(u8, start.slice, "show") and !std.mem.eql(u8, start.slice, "reset")) return false;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        const stmt = (try self.finish_setting_stmt(start)) orelse {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return false;
        };
        try ast.initial_stmts.append(stmt);
        try self.initial_fact_lines.append(self.allocator, .{ .relation = stmt.remember.relation, .args = stmt.remember.args, .line = stmt.remember.line });
        return true;
    }

    /// `portrait <Speaker>: <Look>` (P73-08, D-346): the starting `Portrait` fact, as a
    /// top-level `remember Portrait(<Speaker>, <Look>)` writes it. `start` is consumed.
    fn take_portrait_decl(self: *Parser, ast: *AST, start: Token) !bool {
        if (!std.mem.eql(u8, start.slice, "portrait") or self.current.tag != .identifier or self.current.line != start.line) return false;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        const speaker = self.current.slice;
        try self.advance();
        if (self.current.tag != .colon) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return false;
        }
        try self.advance();
        if (self.current.tag != .identifier or self.current.line != start.line)
            return self.error_at(self.current, "'portrait {s}:' needs a look or image, such as portrait {s}: {s}Portrait", .{ speaker, speaker, speaker });
        const look = self.current.slice;
        try self.advance();
        const args = try self.allocator.alloc([]const u8, 2);
        args[0] = speaker;
        args[1] = look;
        const line: u32 = @intCast(start.line);
        try ast.initial_stmts.append(.{ .remember = .{ .relation = "Portrait", .args = args, .ttl_ticks = 0, .line = line } });
        try self.initial_fact_lines.append(self.allocator, .{ .relation = "Portrait", .args = args, .line = line });
        return true;
    }

    fn take_text_decl(self: *Parser, ast: *AST, start: Token) !bool {
        if (!std.mem.eql(u8, start.slice, "text") or self.current.tag != .identifier or self.current.line != start.line) return false;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        const name_tok = self.current;
        const name = name_tok.slice;
        try self.advance();
        if (self.current.tag != .colon) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return false;
        }
        if (name.len == 0 or std.ascii.isLower(name[0])) {
            return self.error_at(name_tok, "text '{s}' needs a capitalised name (D-161)", .{name});
        }
        for (ast.texts.items) |prior| {
            if (std.mem.eql(u8, prior.name, name)) return self.error_at(start, "text '{s}' is declared twice", .{name});
        }
        try self.advance();
        if (self.current.tag != .indent) {
            return self.error_at(start, "text '{s}' needs indented rows below it, such as 'if Lit(Lamp): \"a lit lamp\"'", .{name});
        }
        try self.advance();
        var rows: std.ArrayListUnmanaged(TextRow) = .empty;
        var has_else = false;
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const at = self.current;
            if (has_else) return self.error_at(at, "text '{s}' has a row after its 'else:'; 'else:' comes last", .{name});
            var cond: ?Expr = null;
            if (at.tag == .kw_if) {
                try self.advance();
                cond = try self.parse_expr();
            } else if (at.tag == .kw_else) {
                try self.advance();
                has_else = true;
            } else {
                return self.error_at(at, "text '{s}' expects 'if <condition>: \"words\"' or 'else: \"words\"'", .{name});
            }
            if (self.current.tag != .colon) return self.error_at(at, "this row of text '{s}' needs a ':' before its words", .{name});
            try self.advance();
            if (self.current.tag != .string_literal) return self.error_at(at, "this row of text '{s}' needs its words in quotes", .{name});
            const words = (try self.expect(.string_literal)).slice;
            try rows.append(self.allocator, .{ .cond = cond, .text = words });
        }
        if (self.current.tag == .dedent) try self.advance();
        if (rows.items.len == 0) return self.error_at(start, "text '{s}' has no rows", .{name});
        try ast.texts.append(self.allocator, .{ .name = name, .rows = try rows.toOwnedSlice(self.allocator), .line = @intCast(start.line) });
        return true;
    }

    /// `verbset <Name>:` and its `verb` lines, with `start` the consumed `verbset` (P68-01, D-319).
    /// Returns false, leaving the tokens alone, when no name and colon follow on its line.
    fn take_verbset_decl(self: *Parser, ast: *AST, start: Token) !bool {
        if (!std.mem.eql(u8, start.slice, "verbset") or self.current.tag != .identifier or self.current.line != start.line) return false;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        const name_tok = self.current;
        const name = name_tok.slice;
        try self.advance();
        if (self.current.tag != .colon) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return false;
        }
        if (name.len == 0 or std.ascii.isLower(name[0])) {
            return self.error_at(name_tok, "verbset '{s}' needs a capitalised name (D-161)", .{name});
        }
        for (ast.verbsets.items) |prior| {
            if (std.mem.eql(u8, prior.name, name)) return self.error_at(start, "verbset '{s}' is declared twice", .{name});
        }
        if (ast.verbsets.items.len == command_mod.MAX_VERBSETS) {
            return self.error_at(start, "a script has at most {d} verbsets", .{command_mod.MAX_VERBSETS});
        }
        try self.advance();
        if (self.current.tag != .indent) {
            return self.error_at(start, "verbset '{s}' needs indented 'verb' lines below it", .{name});
        }
        try self.advance();
        var verbs: std.ArrayListUnmanaged(command_mod.VerbDecl) = .empty;
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const at = self.current;
            if (at.tag != .kw_verb) {
                return self.error_at(at, "verbset '{s}' expects 'verb <Cue>: \"<Label>\" [word \"<Phrase>\"] [at range]'", .{name});
            }
            try self.advance();
            const cue_tok = self.current;
            if (cue_tok.line != at.line or cue_tok.tag != .identifier) {
                return self.error_at(at, "verb in '{s}' needs a cue name, such as 'verb Swims: \"SWIM\"'", .{name});
            }
            const cue = cue_tok.slice;
            if (cue.len == 0 or std.ascii.isLower(cue[0])) {
                return self.error_at(cue_tok, "verb cue '{s}' needs a capitalised name (D-161)", .{cue});
            }
            try self.advance();
            if (self.current.tag != .colon) {
                return self.error_at(at, "verb '{s}' needs a label, such as 'verb {s}: \"SWIM\"'", .{ cue, cue });
            }
            try self.advance();
            if (self.current.line != at.line or self.current.tag != .string_literal) {
                return self.error_at(at, "verb '{s}' needs a label in quotes", .{cue});
            }
            const label = try self.take_one_row("a verb label");
            if (label.len == 0 or label.len > command_mod.MAX_VERB_LABEL) {
                return self.error_at(at, "verb '{s}' label is {d} characters; a label is 1 to {d}", .{ cue, label.len, command_mod.MAX_VERB_LABEL });
            }
            var word: []const u8 = label;
            if (self.current.line == at.line and self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "word")) {
                try self.advance();
                if (self.current.line != at.line or self.current.tag != .string_literal) {
                    return self.error_at(at, "verb '{s}' 'word' needs a phrase in quotes", .{cue});
                }
                word = try self.take_one_row("a verb's phrase");
                if (word.len == 0 or word.len > command_mod.MAX_VERB_WORD) {
                    return self.error_at(at, "verb '{s}' phrase is {d} characters; a phrase is 1 to {d}", .{ cue, word.len, command_mod.MAX_VERB_WORD });
                }
            }
            var at_range = false;
            if (self.current.line == at.line and self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "at")) {
                try self.advance();
                if (self.current.line != at.line or self.current.tag != .identifier or !std.mem.eql(u8, self.current.slice, "range")) {
                    return self.error_at(at, "verb '{s}' expected 'at range'", .{cue});
                }
                try self.advance();
                at_range = true;
            }
            if (self.current.line == at.line and self.current.tag != .dedent and self.current.tag != .eof) {
                return self.error_at(self.current, "unexpected '{s}' on verb '{s}' line", .{ self.current.slice, cue });
            }
            if (verbs.items.len == command_mod.MAX_VERBS_PER_SET) {
                return self.error_at(at, "verbset '{s}' has at most {d} verbs", .{ name, command_mod.MAX_VERBS_PER_SET });
            }
            for (verbs.items) |prior| {
                if (std.mem.eql(u8, prior.cue, cue)) {
                    return self.error_at(at, "verbset '{s}' declares verb '{s}' twice", .{ name, cue });
                }
            }
            try verbs.append(self.allocator, .{ .cue = cue, .label = label, .word = word, .at_range = at_range });
        }
        _ = try self.expect(.dedent);
        if (verbs.items.len == 0) {
            return self.error_at(start, "verbset '{s}' needs at least one verb", .{name});
        }
        try ast.verbsets.append(self.allocator, .{ .name = name, .verbs = try verbs.toOwnedSlice(self.allocator) });
        return true;
    }

    /// `instrument <Name> fm:|sid:` with `start` the consumed `instrument` (P53-04, P54-04).
    /// Returns false, leaving the tokens alone, when `<Name> (fm|sid):` does not follow, so
    /// `instrument` stays usable as an ordinary identifier.
    fn take_instrument_decl(self: *Parser, ast: *AST, start: Token) !bool {
        if (!std.mem.eql(u8, start.slice, "instrument") or self.current.tag != .identifier or self.current.line != start.line) return false;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;

        const name_tok = self.current;
        const name = name_tok.slice;
        try self.advance();

        if (self.current.tag == .colon and self.current.line == start.line) {
            return self.error_at(self.current, "instrument '{s}' needs a kind before ':', such as 'instrument {s} fm:' or 'instrument {s} sid:'", .{ name, name, name });
        }
        if (self.current.tag != .identifier or self.current.line != start.line or
            (!std.mem.eql(u8, self.current.slice, "fm") and !std.mem.eql(u8, self.current.slice, "sid")))
        {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return false;
        }
        const kind_tok = self.current;
        try self.advance();
        if (self.current.tag != .colon or self.current.line != start.line) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return false;
        }
        const is_sid = std.mem.eql(u8, kind_tok.slice, "sid");
        try self.advance(); // consume ':'

        if (name.len == 0 or name.len > mml.MAX_INSTRUMENT_NAME) {
            return self.error_at(name_tok, "instrument name '{s}' must be 1 to {d} characters", .{ name, mml.MAX_INSTRUMENT_NAME });
        }
        for (name) |c| {
            const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_';
            if (!ok) return self.error_at(name_tok, "instrument name '{s}' must use letters, digits, or '_'", .{name});
        }
        for (ast.fm_patches.items) |prior| {
            if (std.mem.eql(u8, prior.name, name)) return self.error_at(name_tok, "instrument '{s}' is declared twice", .{name});
        }
        for (ast.sid_patches.items) |prior| {
            if (std.mem.eql(u8, prior.name, name)) return self.error_at(name_tok, "instrument '{s}' is declared twice", .{name});
        }

        if (is_sid) {
            if (ast.sid_patches.items.len >= mml.MAX_CUSTOM_SID) {
                return self.error_at(start, "a script declares at most {d} custom SID instruments", .{mml.MAX_CUSTOM_SID});
            }
            const patch = try self.parse_sid_instrument(name);
            try ast.sid_patches.append(.{
                .name = name,
                .patch = patch,
                .line = @intCast(start.line),
                .end_line = @max(@as(u32, @intCast(start.line)), self.last_line),
            });
        } else {
            if (ast.fm_patches.items.len >= mml.MAX_CUSTOM_FM) {
                return self.error_at(start, "a script declares at most {d} custom FM instruments", .{mml.MAX_CUSTOM_FM});
            }
            const patch = try self.parse_fm_instrument(name);
            try ast.fm_patches.append(.{
                .name = name,
                .patch = patch,
                .line = @intCast(start.line),
                .end_line = @max(@as(u32, @intCast(start.line)), self.last_line),
            });
        }
        return true;
    }

    fn parse_fm_instrument(self: *Parser, name: []const u8) !mml.FmPatch {
        var patch = mml.FmPatch{};
        var seen_algo = false;
        var seen_fb = false;
        var seen_mod = false;
        var seen_car = false;

        if (self.current.tag != .indent) return patch;
        try self.advance();
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const at = self.current;
            if (at.tag != .identifier) {
                return self.error_at(at, "instrument '{s}' expects 'algorithm', 'feedback', 'modulator', or 'carrier', found '{s}'", .{ name, at.slice });
            }
            const field = at.slice;
            try self.advance();
            if (std.mem.eql(u8, field, "algorithm")) {
                if (seen_algo) return self.error_at(at, "instrument '{s}' declares 'algorithm' twice", .{name});
                seen_algo = true;
                const v_tok = self.current;
                if (v_tok.tag != .identifier or v_tok.line != at.line) {
                    return self.error_at(v_tok, "instrument '{s}' algorithm must be 'fm' or 'additive'", .{name});
                }
                if (std.mem.eql(u8, v_tok.slice, "fm")) {
                    patch.algorithm = .fm;
                } else if (std.mem.eql(u8, v_tok.slice, "additive")) {
                    patch.algorithm = .additive;
                } else {
                    return self.error_at(v_tok, "instrument '{s}' algorithm must be 'fm' or 'additive', found '{s}'", .{ name, v_tok.slice });
                }
                try self.advance();
                try self.expect_line_end(at.line, "algorithm");
            } else if (std.mem.eql(u8, field, "feedback")) {
                if (seen_fb) return self.error_at(at, "instrument '{s}' declares 'feedback' twice", .{name});
                seen_fb = true;
                if (self.current.line != at.line) return self.error_at(at, "instrument '{s}' feedback needs a number from 0 to 7", .{name});
                const fb_tok = self.current;
                const fb = try self.take_u32();
                if (fb > 7) return self.error_at(fb_tok, "instrument '{s}' feedback must be 0 to 7", .{name});
                patch.feedback = @intCast(fb);
                try self.expect_line_end(at.line, "feedback");
            } else if (std.mem.eql(u8, field, "modulator")) {
                if (seen_mod) return self.error_at(at, "instrument '{s}' declares 'modulator' twice", .{name});
                seen_mod = true;
                try self.parse_fm_op_params(name, at, &patch.modulator);
            } else if (std.mem.eql(u8, field, "carrier")) {
                if (seen_car) return self.error_at(at, "instrument '{s}' declares 'carrier' twice", .{name});
                seen_car = true;
                try self.parse_fm_op_params(name, at, &patch.carrier);
            } else {
                return self.error_at(at, "instrument '{s}' expects 'algorithm', 'feedback', 'modulator', or 'carrier', found '{s}'", .{ name, field });
            }
        }
        _ = try self.expect(.dedent);
        return patch;
    }

    fn expect_line_end(self: *Parser, line: u32, label: []const u8) !void {
        if (self.current.line == line and self.current.tag != .dedent and self.current.tag != .eof) {
            return self.error_at(self.current, "unexpected '{s}' after {s}", .{ self.current.slice, label });
        }
    }

    fn consume_param_comma(self: *Parser, line_tok: Token, k_tok: Token) !void {
        if (self.current.tag == .comma and self.current.line == line_tok.line) {
            try self.advance();
            if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
                return self.error_at(k_tok, "expected parameter after ',' on {s} line", .{line_tok.slice});
            }
        }
    }

    fn take_u16_bounded(self: *Parser, min: u32, max: u32, msg: []const u8) !u16 {
        const tok = self.current;
        const v = try self.take_u32();
        if (v < min or v > max) return self.error_at(tok, "{s}", .{msg});
        return @intCast(v);
    }

    fn parse_sid_instrument(self: *Parser, name: []const u8) !mml.SidPatch {
        var patch = mml.SidPatch{};
        var seen: u8 = 0;
        if (self.current.tag != .indent) return patch;
        try self.advance();
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const at = self.current;
            if (at.tag != .identifier) {
                return self.error_at(at, "instrument '{s}' expects 'wave', 'duty', 'pwm', 'sync', 'filter', 'envelope', or 'arp', found '{s}'", .{ name, at.slice });
            }
            const field = at.slice;
            try self.advance();
            if (std.mem.eql(u8, field, "wave")) {
                if (seen & 0x01 != 0) return self.error_at(at, "instrument '{s}' declares 'wave' twice", .{name});
                seen |= 0x01;
                patch.wave = try self.parse_sid_wave(name, at);
            } else if (std.mem.eql(u8, field, "duty")) {
                if (seen & 0x02 != 0) return self.error_at(at, "instrument '{s}' declares 'duty' twice", .{name});
                seen |= 0x02;
                if (self.current.line != at.line) return self.error_at(at, "instrument '{s}' duty must be 2048 to 63488", .{name});
                patch.duty = try self.take_u16_bounded(2048, 63488, "SID duty must be 2048 to 63488");
                try self.expect_line_end(at.line, "duty");
            } else if (std.mem.eql(u8, field, "pwm")) {
                if (seen & 0x04 != 0) return self.error_at(at, "instrument '{s}' declares 'pwm' twice", .{name});
                seen |= 0x04;
                try self.parse_sid_pwm(name, at, &patch);
            } else if (std.mem.eql(u8, field, "sync")) {
                if (seen & 0x08 != 0) return self.error_at(at, "instrument '{s}' declares 'sync' twice", .{name});
                seen |= 0x08;
                try self.parse_sid_sync(name, at, &patch);
            } else if (std.mem.eql(u8, field, "filter")) {
                if (seen & 0x10 != 0) return self.error_at(at, "instrument '{s}' declares 'filter' twice", .{name});
                seen |= 0x10;
                try self.parse_sid_filter(name, at, &patch);
            } else if (std.mem.eql(u8, field, "envelope")) {
                if (seen & 0x20 != 0) return self.error_at(at, "instrument '{s}' declares 'envelope' twice", .{name});
                seen |= 0x20;
                try self.parse_sid_envelope(name, at, &patch);
            } else if (std.mem.eql(u8, field, "arp")) {
                if (seen & 0x40 != 0) return self.error_at(at, "instrument '{s}' declares 'arp' twice", .{name});
                seen |= 0x40;
                try self.parse_sid_arp(name, at, &patch);
            } else {
                return self.error_at(at, "instrument '{s}' expects 'wave', 'duty', 'pwm', 'sync', 'filter', 'envelope', or 'arp', found '{s}'", .{ name, field });
            }
        }
        _ = try self.expect(.dedent);
        return patch;
    }

    fn parse_sid_wave(self: *Parser, inst_name: []const u8, line_tok: Token) !mml.SidWave {
        if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
            return self.error_at(line_tok, "instrument '{s}' wave needs triangle, saw, pulse, or noise", .{inst_name});
        }
        var wave = mml.SidWave{ .pulse = false };
        var any = false;
        while (self.current.line == line_tok.line and self.current.tag != .dedent and self.current.tag != .eof) {
            const w_tok = self.current;
            if (w_tok.tag != .identifier) {
                return self.error_at(w_tok, "wave must name triangle, saw, pulse, or noise, found '{s}'", .{w_tok.slice});
            }
            if (std.mem.eql(u8, w_tok.slice, "triangle")) {
                if (wave.triangle) return self.error_at(w_tok, "duplicate SID waveform 'triangle'", .{});
                wave.triangle = true;
            } else if (std.mem.eql(u8, w_tok.slice, "saw")) {
                if (wave.saw) return self.error_at(w_tok, "duplicate SID waveform 'saw'", .{});
                wave.saw = true;
            } else if (std.mem.eql(u8, w_tok.slice, "pulse")) {
                if (wave.pulse) return self.error_at(w_tok, "duplicate SID waveform 'pulse'", .{});
                wave.pulse = true;
            } else if (std.mem.eql(u8, w_tok.slice, "noise")) {
                if (wave.noise) return self.error_at(w_tok, "duplicate SID waveform 'noise'", .{});
                wave.noise = true;
            } else {
                return self.error_at(w_tok, "unknown SID waveform '{s}'; use triangle, saw, pulse, or noise", .{w_tok.slice});
            }
            any = true;
            try self.advance();
            try self.consume_param_comma(line_tok, w_tok);
        }
        if (!any) return self.error_at(line_tok, "instrument '{s}' wave needs at least one waveform", .{inst_name});
        return wave;
    }

    fn parse_sid_pwm(self: *Parser, inst_name: []const u8, line_tok: Token, patch: *mml.SidPatch) !void {
        if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
            return self.error_at(line_tok, "instrument '{s}' pwm needs rate or depth", .{inst_name});
        }
        var seen: u8 = 0;
        while (self.current.line == line_tok.line and self.current.tag != .dedent and self.current.tag != .eof) {
            const k_tok = self.current;
            if (k_tok.tag != .identifier) return self.error_at(k_tok, "expected pwm parameter 'rate' or 'depth', found '{s}'", .{k_tok.slice});
            const key = k_tok.slice;
            try self.advance();
            if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
                return self.error_at(k_tok, "instrument '{s}' pwm parameter '{s}' needs a value", .{ inst_name, key });
            }
            if (std.mem.eql(u8, key, "rate")) {
                if (seen & 0x01 != 0) return self.error_at(k_tok, "duplicate parameter 'rate'", .{});
                seen |= 0x01;
                patch.pwm_rate = try self.take_u32();
            } else if (std.mem.eql(u8, key, "depth")) {
                if (seen & 0x02 != 0) return self.error_at(k_tok, "duplicate parameter 'depth'", .{});
                seen |= 0x02;
                patch.pwm_depth = try self.take_u16_bounded(0, 65535, "pwm depth must be 0 to 65535");
            } else {
                return self.error_at(k_tok, "unknown pwm parameter '{s}'; use rate or depth", .{key});
            }
            try self.consume_param_comma(line_tok, k_tok);
        }
    }

    fn parse_sid_sync(self: *Parser, inst_name: []const u8, line_tok: Token, patch: *mml.SidPatch) !void {
        if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
            return self.error_at(line_tok, "instrument '{s}' sync needs hard, ring, semitones, or detune", .{inst_name});
        }
        var seen: u8 = 0;
        while (self.current.line == line_tok.line and self.current.tag != .dedent and self.current.tag != .eof) {
            const k_tok = self.current;
            if (k_tok.tag != .identifier) return self.error_at(k_tok, "expected sync parameter name, found '{s}'", .{k_tok.slice});
            const key = k_tok.slice;
            try self.advance();
            if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
                return self.error_at(k_tok, "instrument '{s}' sync parameter '{s}' needs a value", .{ inst_name, key });
            }
            if (std.mem.eql(u8, key, "hard")) {
                if (seen & 0x01 != 0) return self.error_at(k_tok, "duplicate parameter 'hard'", .{});
                seen |= 0x01;
                patch.hard_sync = try self.take_bool();
            } else if (std.mem.eql(u8, key, "ring")) {
                if (seen & 0x02 != 0) return self.error_at(k_tok, "duplicate parameter 'ring'", .{});
                seen |= 0x02;
                patch.ring_mod = try self.take_bool();
            } else if (std.mem.eql(u8, key, "semitones")) {
                if (seen & 0x04 != 0) return self.error_at(k_tok, "duplicate parameter 'semitones'", .{});
                seen |= 0x04;
                const v_tok = self.current;
                const v = try self.take_i32();
                if (v < -24 or v > 24) return self.error_at(v_tok, "sync semitones must be -24 to 24", .{});
                patch.sync_semitones = @intCast(v);
            } else if (std.mem.eql(u8, key, "detune")) {
                if (seen & 0x08 != 0) return self.error_at(k_tok, "duplicate parameter 'detune'", .{});
                seen |= 0x08;
                patch.sync_detune = try self.take_i32();
            } else {
                return self.error_at(k_tok, "unknown sync parameter '{s}'; use hard, ring, semitones, or detune", .{key});
            }
            try self.consume_param_comma(line_tok, k_tok);
        }
    }

    fn parse_sid_filter(self: *Parser, inst_name: []const u8, line_tok: Token, patch: *mml.SidPatch) !void {
        if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
            return self.error_at(line_tok, "instrument '{s}' filter needs mode, cutoff, sweep, or resonance", .{inst_name});
        }
        var seen: u8 = 0;
        while (self.current.line == line_tok.line and self.current.tag != .dedent and self.current.tag != .eof) {
            const k_tok = self.current;
            if (k_tok.tag != .identifier) return self.error_at(k_tok, "expected filter parameter name, found '{s}'", .{k_tok.slice});
            const key = k_tok.slice;
            try self.advance();
            if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
                return self.error_at(k_tok, "instrument '{s}' filter parameter '{s}' needs a value", .{ inst_name, key });
            }
            if (std.mem.eql(u8, key, "mode")) {
                if (seen & 0x01 != 0) return self.error_at(k_tok, "duplicate parameter 'mode'", .{});
                seen |= 0x01;
                const m_tok = self.current;
                if (m_tok.tag != .identifier) return self.error_at(m_tok, "filter mode must be off, low_pass, band_pass, or high_pass", .{});
                if (std.mem.eql(u8, m_tok.slice, "off")) {
                    patch.filter_mode = .off;
                } else if (std.mem.eql(u8, m_tok.slice, "low_pass")) {
                    patch.filter_mode = .low_pass;
                } else if (std.mem.eql(u8, m_tok.slice, "band_pass")) {
                    patch.filter_mode = .band_pass;
                } else if (std.mem.eql(u8, m_tok.slice, "high_pass")) {
                    patch.filter_mode = .high_pass;
                } else {
                    return self.error_at(m_tok, "unknown SID filter mode '{s}'; use off, low_pass, band_pass, or high_pass", .{m_tok.slice});
                }
                try self.advance();
            } else if (std.mem.eql(u8, key, "cutoff")) {
                if (seen & 0x02 != 0) return self.error_at(k_tok, "duplicate parameter 'cutoff'", .{});
                seen |= 0x02;
                patch.cutoff = try self.take_u16_bounded(128, 16384, "SID cutoff must be 128 to 16384");
            } else if (std.mem.eql(u8, key, "sweep")) {
                if (seen & 0x04 != 0) return self.error_at(k_tok, "duplicate parameter 'sweep'", .{});
                seen |= 0x04;
                const s_tok = self.current;
                const v = try self.take_i32();
                if (v < std.math.minInt(i16) or v > std.math.maxInt(i16)) return self.error_at(s_tok, "filter sweep must be -32768 to 32767", .{});
                patch.cutoff_sweep = @intCast(v);
            } else if (std.mem.eql(u8, key, "resonance")) {
                if (seen & 0x08 != 0) return self.error_at(k_tok, "duplicate parameter 'resonance'", .{});
                seen |= 0x08;
                patch.resonance = @intCast(try self.take_u16_bounded(0, 255, "resonance must be 0 to 255"));
            } else {
                return self.error_at(k_tok, "unknown filter parameter '{s}'; use mode, cutoff, sweep, or resonance", .{key});
            }
            try self.consume_param_comma(line_tok, k_tok);
        }
    }

    fn parse_sid_envelope(self: *Parser, inst_name: []const u8, line_tok: Token, patch: *mml.SidPatch) !void {
        if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
            return self.error_at(line_tok, "instrument '{s}' envelope needs attack, decay, sustain, or release", .{inst_name});
        }
        var seen: u8 = 0;
        while (self.current.line == line_tok.line and self.current.tag != .dedent and self.current.tag != .eof) {
            const k_tok = self.current;
            if (k_tok.tag != .identifier) return self.error_at(k_tok, "expected envelope parameter name, found '{s}'", .{k_tok.slice});
            const key = k_tok.slice;
            try self.advance();
            if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
                return self.error_at(k_tok, "instrument '{s}' envelope parameter '{s}' needs a value", .{ inst_name, key });
            }
            if (std.mem.eql(u8, key, "attack")) {
                if (seen & 0x01 != 0) return self.error_at(k_tok, "duplicate parameter 'attack'", .{});
                seen |= 0x01;
                patch.attack = try self.take_u16_bounded(0, 65535, "attack must be 0 to 65535");
            } else if (std.mem.eql(u8, key, "decay")) {
                if (seen & 0x02 != 0) return self.error_at(k_tok, "duplicate parameter 'decay'", .{});
                seen |= 0x02;
                patch.decay = try self.take_u16_bounded(0, 65535, "decay must be 0 to 65535");
            } else if (std.mem.eql(u8, key, "sustain")) {
                if (seen & 0x04 != 0) return self.error_at(k_tok, "duplicate parameter 'sustain'", .{});
                seen |= 0x04;
                patch.sustain = try self.take_u16_bounded(0, 256, "sustain must be 0 to 256");
            } else if (std.mem.eql(u8, key, "release")) {
                if (seen & 0x08 != 0) return self.error_at(k_tok, "duplicate parameter 'release'", .{});
                seen |= 0x08;
                patch.release = try self.take_u16_bounded(0, 65535, "release must be 0 to 65535");
            } else {
                return self.error_at(k_tok, "unknown envelope parameter '{s}'; use attack, decay, sustain, or release", .{key});
            }
            try self.consume_param_comma(line_tok, k_tok);
        }
    }

    fn parse_sid_arp(self: *Parser, inst_name: []const u8, line_tok: Token, patch: *mml.SidPatch) !void {
        if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
            return self.error_at(line_tok, "instrument '{s}' arp needs off, offsets, or samples", .{inst_name});
        }
        var seen: u8 = 0;
        while (self.current.line == line_tok.line and self.current.tag != .dedent and self.current.tag != .eof) {
            const k_tok = self.current;
            if (k_tok.tag != .identifier) return self.error_at(k_tok, "expected arp parameter name, found '{s}'", .{k_tok.slice});
            const key = k_tok.slice;
            try self.advance();
            if (std.mem.eql(u8, key, "off")) {
                if (seen & 0x01 != 0) return self.error_at(k_tok, "duplicate arp pattern setting", .{});
                seen |= 0x01;
                patch.arp_offsets = .{ 0, 0, 0 };
                patch.arp_len = 1;
            } else if (std.mem.eql(u8, key, "offsets")) {
                if (seen & 0x01 != 0) return self.error_at(k_tok, "duplicate arp pattern setting", .{});
                seen |= 0x01;
                if (self.current.line != line_tok.line) return self.error_at(k_tok, "arp offsets needs two numbers from -24 to 24", .{});
                const t1 = self.current;
                const o1 = try self.take_i32();
                if (o1 < -24 or o1 > 24) return self.error_at(t1, "arp offsets must be -24 to 24", .{});
                if (self.current.line != line_tok.line) return self.error_at(k_tok, "arp offsets needs two numbers from -24 to 24", .{});
                const t2 = self.current;
                const o2 = try self.take_i32();
                if (o2 < -24 or o2 > 24) return self.error_at(t2, "arp offsets must be -24 to 24", .{});
                patch.arp_offsets = .{ 0, @intCast(o1), @intCast(o2) };
                patch.arp_len = 3;
            } else if (std.mem.eql(u8, key, "samples")) {
                if (seen & 0x02 != 0) return self.error_at(k_tok, "duplicate parameter 'samples'", .{});
                seen |= 0x02;
                if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
                    return self.error_at(k_tok, "instrument '{s}' arp parameter 'samples' needs a value", .{inst_name});
                }
                patch.arp_samples = try self.take_u16_bounded(1, 65535, "arp samples must be 1 to 65535");
            } else {
                return self.error_at(k_tok, "unknown arp parameter '{s}'; use off, offsets, or samples", .{key});
            }
            try self.consume_param_comma(line_tok, k_tok);
        }
    }

    fn parse_fm_op_params(self: *Parser, inst_name: []const u8, line_tok: Token, op: *mml.FmOp) !void {
        if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
            return self.error_at(line_tok, "instrument '{s}' {s} needs parameters such as 'mult 2, wave sine'", .{ inst_name, line_tok.slice });
        }
        var seen: u8 = 0;
        while (self.current.line == line_tok.line and self.current.tag != .dedent and self.current.tag != .eof) {
            const k_tok = self.current;
            if (k_tok.tag != .identifier) {
                return self.error_at(k_tok, "expected FM operator parameter name, found '{s}'", .{k_tok.slice});
            }
            const key = k_tok.slice;
            try self.advance();
            if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
                return self.error_at(k_tok, "instrument '{s}' {s} parameter '{s}' needs a value", .{ inst_name, line_tok.slice, key });
            }
            if (std.mem.eql(u8, key, "mult")) {
                if (seen & 0x01 != 0) return self.error_at(k_tok, "duplicate parameter 'mult'", .{});
                seen |= 0x01;
                const v_tok = self.current;
                const v = try self.take_u32();
                if (v == 0 or v > 255) return self.error_at(v_tok, "mult must be 1 to 255", .{});
                op.mult = @intCast(v);
            } else if (std.mem.eql(u8, key, "detune")) {
                if (seen & 0x02 != 0) return self.error_at(k_tok, "duplicate parameter 'detune'", .{});
                seen |= 0x02;
                op.detune = try self.take_i32();
            } else if (std.mem.eql(u8, key, "wave")) {
                if (seen & 0x04 != 0) return self.error_at(k_tok, "duplicate parameter 'wave'", .{});
                seen |= 0x04;
                const w_tok = self.current;
                if (w_tok.tag != .identifier) return self.error_at(w_tok, "wave must be sine, half_sine, abs_sine, or quarter_sine", .{});
                if (std.mem.eql(u8, w_tok.slice, "sine")) {
                    op.wave = .sine;
                } else if (std.mem.eql(u8, w_tok.slice, "half_sine")) {
                    op.wave = .half_sine;
                } else if (std.mem.eql(u8, w_tok.slice, "abs_sine")) {
                    op.wave = .abs_sine;
                } else if (std.mem.eql(u8, w_tok.slice, "quarter_sine")) {
                    op.wave = .quarter_sine;
                } else {
                    return self.error_at(w_tok, "unknown FM wave '{s}'; use sine, half_sine, abs_sine, or quarter_sine", .{w_tok.slice});
                }
                try self.advance();
            } else if (std.mem.eql(u8, key, "level")) {
                if (seen & 0x08 != 0) return self.error_at(k_tok, "duplicate parameter 'level'", .{});
                seen |= 0x08;
                const v_tok = self.current;
                const v = try self.take_u32();
                if (v > 255) return self.error_at(v_tok, "level must be 0 to 255", .{});
                op.level = @intCast(v);
            } else if (std.mem.eql(u8, key, "attack")) {
                if (seen & 0x10 != 0) return self.error_at(k_tok, "duplicate parameter 'attack'", .{});
                seen |= 0x10;
                const v_tok = self.current;
                const v = try self.take_u32();
                if (v > 65535) return self.error_at(v_tok, "attack must be 0 to 65535", .{});
                op.attack = @intCast(v);
            } else if (std.mem.eql(u8, key, "decay")) {
                if (seen & 0x20 != 0) return self.error_at(k_tok, "duplicate parameter 'decay'", .{});
                seen |= 0x20;
                const v_tok = self.current;
                const v = try self.take_u32();
                if (v > 65535) return self.error_at(v_tok, "decay must be 0 to 65535", .{});
                op.decay = @intCast(v);
            } else if (std.mem.eql(u8, key, "sustain")) {
                if (seen & 0x40 != 0) return self.error_at(k_tok, "duplicate parameter 'sustain'", .{});
                seen |= 0x40;
                const v_tok = self.current;
                const v = try self.take_u32();
                if (v > 256) return self.error_at(v_tok, "sustain must be 0 to 256", .{});
                op.sustain = @intCast(v);
            } else if (std.mem.eql(u8, key, "release")) {
                if (seen & 0x80 != 0) return self.error_at(k_tok, "duplicate parameter 'release'", .{});
                seen |= 0x80;
                const v_tok = self.current;
                const v = try self.take_u32();
                if (v > 65535) return self.error_at(v_tok, "release must be 0 to 65535", .{});
                op.release = @intCast(v);
            } else {
                return self.error_at(k_tok, "unknown FM operator parameter '{s}'; use mult, detune, wave, level, attack, decay, sustain, or release", .{key});
            }

            if (self.current.tag == .comma and self.current.line == line_tok.line) {
                try self.advance();
                if (self.current.line != line_tok.line or self.current.tag == .dedent or self.current.tag == .eof) {
                    return self.error_at(k_tok, "expected parameter after ',' on {s} line", .{line_tok.slice});
                }
            }
        }
    }

    /// One word, or a quoted name: a scene before a mark on the same line (D-235).
    fn take_one_name(self: *Parser) ![]const u8 {
        if (self.current.tag == .string_literal) return (try self.expect(.string_literal)).slice;
        return (try self.expect(.identifier)).slice;
    }

    /// `branch <Name>` after a consumed `open` (D-235), or null with the tokens left alone.
    fn take_open_branch(self: *Parser, start: Token) !?Stmt {
        if (!std.mem.eql(u8, start.slice, "open") or self.current.tag != .identifier or !std.mem.eql(u8, self.current.slice, "branch") or self.current.line != start.line) return null;
        try self.advance();
        if (self.current.line != start.line) return self.error_at(start, "open branch needs a name, such as 'open branch Borrowed'", .{});
        const name = try self.parse_name();
        const line: u32 = @intCast(start.line);
        const col: u32 = @intCast(start.col);
        try self.run_refs.append(self.allocator, .{ .kind = .branch, .name = name, .line = line, .column = col });
        return Stmt{ .open_branch = .{ .name = name, .line = line, .col = col } };
    }

    /// `place <Thing> at <Scene> <Mark>` with `start` the current `place` (D-235), or null with
    /// the tokens left alone when `at` does not follow the name.
    fn take_place(self: *Parser, start: Token) !?Stmt {
        if (!std.mem.eql(u8, start.slice, "place")) return null;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        try self.advance();
        if ((self.current.tag != .identifier and self.current.tag != .string_literal) or self.current.line != start.line) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return null;
        }
        const thing = if (self.current.tag == .string_literal) (try self.expect(.string_literal)).slice else (try self.expect(.identifier)).slice;
        if (!std.mem.eql(u8, self.current.slice, "at") or self.current.line != start.line) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return null;
        }
        try self.advance();
        const scene = try self.take_one_name();
        if (self.current.line != start.line) return self.error_at(start, "place '{s}' needs a scene and a mark, such as 'place {s} at Hall Gate' (quote a scene of more than one word)", .{ thing, thing });
        const mark = try self.parse_name();
        return Stmt{ .place_thing = .{ .thing = thing, .scene = scene, .mark = mark, .line = @intCast(start.line), .col = @intCast(start.col) } };
    }

    fn take_talk(self: *Parser, start: Token) !?Stmt {
        if (!std.mem.eql(u8, start.slice, "talk")) return null;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        try self.advance();
        if (self.current.tag != .identifier or self.current.line != start.line) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return null;
        }
        const name = self.current.slice;
        try self.advance();
        var args: std.ArrayListUnmanaged([]const u8) = .empty;
        if (self.current.tag == .lparen and self.current.line == start.line) {
            try self.advance();
            while (self.current.tag != .rparen) {
                if (self.current.line != start.line or (self.current.tag != .identifier and self.current.tag != .string_literal))
                    return self.error_at(start, "'talk {s}(...)' gives the dialogue's values, such as talk {s}(Tellwright)", .{ name, name });
                try args.append(self.allocator, try self.parse_name());
                if (self.current.tag == .comma) try self.advance();
            }
            try self.advance();
        }
        return Stmt{ .talk = .{ .name = name, .line = @intCast(start.line), .args = try args.toOwnedSlice(self.allocator) } };
    }

    /// `dialogue <Name>:` and its lines (P47-15, D-206); `start` is the consumed `dialogue`.
    fn parse_dialogue(self: *Parser, start: Token) !void {
        const name_tok = try self.expect(.identifier);
        var params: std.ArrayListUnmanaged([]const u8) = .empty;
        if (self.current.tag == .lparen and self.current.line == name_tok.line) {
            try self.advance();
            while (self.current.tag != .rparen) {
                const p = self.current;
                if (p.tag != .identifier or p.line != name_tok.line or !std.ascii.isLower(p.slice[0]))
                    return self.error_at(p, "dialogue '{s}' takes lowercase names in its brackets, such as dialogue {s}(who):", .{ name_tok.slice, name_tok.slice });
                for (params.items) |prior| if (std.mem.eql(u8, prior, p.slice))
                    return self.error_at(p, "dialogue '{s}' names '{s}' twice", .{ name_tok.slice, p.slice });
                try params.append(self.allocator, p.slice);
                try self.advance();
                if (self.current.tag == .comma) try self.advance();
            }
            try self.advance();
        }
        if (self.current.tag != .colon) return self.error_at(self.current, "dialogue '{s}' expects ':' and its lines below it", .{name_tok.slice});
        try self.advance();
        _ = try self.expect(.indent);
        var speaker: []const u8 = "";
        if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "speaker")) {
            try self.advance();
            speaker = try self.parse_name();
        }
        const body = try self.parse_dialogue_lines(name_tok.slice, speaker);
        _ = try self.expect(.dedent);
        for (self.dialogue_srcs.items) |prior| if (std.mem.eql(u8, prior.name, name_tok.slice))
            return self.error_at(name_tok, "dialogue '{s}' is declared twice", .{name_tok.slice});
        try self.dialogue_srcs.append(self.allocator, .{ .name = name_tok.slice, .params = try params.toOwnedSlice(self.allocator), .speaker = speaker, .line = @intCast(start.line), .end_line = self.last_line, .body = body });
    }

    /// A dialogue's lines (D-206 item 2, D-323): `say`, `choice` with its guard and nested lines,
    /// `remember`, `forget`, `talk`, and the bounded staging actions (`wait`, `animate`, `act`,
    /// `fire`, `shake screen`). A `say` without a speaker takes the dialogue's.
    fn parse_dialogue_lines(self: *Parser, dialogue: []const u8, speaker: []const u8) ![]const Stmt {
        if (self.stmt_depth >= MAX_STMT_DEPTH) return error.NestingTooDeep;
        self.stmt_depth += 1;
        defer self.stmt_depth -= 1;
        var list = std.array_list.Managed(Stmt).init(self.allocator);
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const at = self.current;
            switch (at.tag) {
                .kw_say => {
                    try self.advance();
                    var who = speaker;
                    if (self.current.tag != .string_literal) {
                        who = try self.parse_name();
                        const staged = std.mem.eql(u8, who, STAGE_SPEAKER);
                        if (staged) try self.removed(at, OLD_SAY_SCENE);
                        const colon = self.lexer.pos;
                        _ = try self.expect(.colon);
                        if (staged) try self.old_say_scene(at, colon);
                    } else if (speaker.len == 0) {
                        return self.error_at(at, "dialogue '{s}' has no 'speaker' line, so this 'say' needs one: say <Name>: \"...\"", .{dialogue});
                    }
                    const text = (try self.expect(.string_literal)).slice;
                    try list.append(.{ .say = .{ .speaker = who, .text = text, .line = @intCast(at.line), .dialogue = true } });
                },
                .kw_remember => try list.append(try self.parse_remember_stmt()),
                .kw_forget => try list.append(try self.parse_forget_stmt()),
                .kw_wait => try list.append(try self.parse_wait_stmt()),
                .kw_animate => try list.append(try self.parse_animate_stmt()),
                // Number writes change facts as `remember` does, and the Studio editor keeps
                // every dialogue line as text (D-323), so they belong here too (D-364).
                .kw_roll => try list.append(try self.parse_roll_into()),
                .kw_choice => {
                    var choices = std.array_list.Managed(DialogueChoice).init(self.allocator);
                    while (self.current.tag == .kw_choice) {
                        const choice_line: u32 = @intCast(self.current.line);
                        try self.advance();
                        const text = (try self.expect(.string_literal)).slice;
                        var guard: ?Expr = null;
                        if (self.current.tag == .kw_if) {
                            try self.advance();
                            guard = try self.parse_expr();
                        }
                        var where_patterns = std.array_list.Managed(FactPattern).init(self.allocator);
                        if (self.current.tag == .kw_where) {
                            try self.advance();
                            try self.parse_where_clauses(&where_patterns, false);
                        }
                        const window = try self.parse_choice_window(choice_line);
                        _ = try self.expect(.colon);
                        _ = try self.expect(.indent);
                        const body = try self.parse_dialogue_lines(dialogue, speaker);
                        _ = try self.expect(.dedent);
                        try choices.append(.{ .text = text, .guard = guard, .where_patterns = try where_patterns.toOwnedSlice(), .from = window.from, .take = window.take, .body = body, .line = choice_line });
                    }
                    try list.append(.{ .choice_block = try choices.toOwnedSlice() });
                },
                .identifier => {
                    if (try self.take_talk(at)) |talk| {
                        try list.append(talk);
                        continue;
                    }
                    if (try self.take_adjust(at)) |stmt| {
                        try list.append(stmt);
                        continue;
                    }
                    if (try self.take_narrate(at)) |stmt| {
                        try list.append(stmt);
                        continue;
                    }
                    if (try self.take_prompt(at)) |stmt| {
                        try list.append(stmt);
                        continue;
                    }
                    if (try self.take_setting_stmt(at)) |stmt| {
                        try list.append(stmt);
                        continue;
                    }
                    if (std.mem.eql(u8, at.slice, "shake") and self.next_word_on_line(at, "screen", "screen") != null) {
                        try list.append(try self.parse_shake_stmt(at));
                        continue;
                    }
                    if (std.mem.eql(u8, at.slice, "act")) {
                        try self.advance();
                        if (self.current.tag == .identifier and self.current.line == at.line) {
                            try list.append(try self.parse_act_cue_stmt(at));
                            continue;
                        }
                        return self.error_at(at, "act expects a cue with an actor and a target, such as 'act TalksTo(Hero, Purser)'", .{});
                    }
                    if (std.mem.eql(u8, at.slice, "fire")) {
                        try self.advance();
                        if (self.current.tag == .identifier and self.current.line == at.line) {
                            try list.append(try self.parse_fire_cue_stmt(at));
                            continue;
                        }
                        return self.error_at(at, "fire expects a cue, such as 'fire Answers(Keeper, Hero)'", .{});
                    }
                    if (std.mem.eql(u8, at.slice, "echo")) {
                        try self.advance();
                        try list.append(try self.parse_echo_payload(at));
                        continue;
                    }
                    if (std.mem.eql(u8, at.slice, "speaker")) return self.error_at(at, "dialogue '{s}' names its speaker once, on its first line", .{dialogue});
                    return self.error_at(at, "a dialogue holds 'say', 'prompt', 'choice', 'remember', 'forget', 'raise', 'lower', 'roll ... into', 'talk', and staging lines ('wait', 'animate', 'act', 'fire', 'shake screen'); '{s}' belongs in a handler or routine", .{at.slice});
                },
                else => return self.error_at(at, "a dialogue holds 'say', 'prompt', 'choice', 'remember', 'forget', 'raise', 'lower', 'roll ... into', 'talk', and staging lines ('wait', 'animate', 'act', 'fire', 'shake screen'); '{s}' belongs in a handler or routine", .{at.slice}),
            }
        }
        return list.toOwnedSlice();
    }

    /// Replaces every `talk <Name>` with that dialogue's lines (P47-15, D-206 item 1), so a
    /// dialogue compiles to the same choice sets as inline choices. An unknown dialogue, or one
    /// that talks round to itself, is refused at the `talk` that reaches it.
    fn expand_talks(self: *Parser, ast: *AST) !void {
        const dialogues = self.dialogue_srcs.items;
        var stack: std.ArrayListUnmanaged([]const u8) = .empty;
        for (ast.routines.items) |*r| r.body = try self.expand_body(dialogues, &stack, r.body);
        for (ast.cue_handlers.items) |*h| h.body = try self.expand_body(dialogues, &stack, h.body);
        for (ast.when_rules.items) |*r| r.body = try self.expand_body(dialogues, &stack, r.body);
        ast.initial_stmts.items = @constCast(try self.expand_body(dialogues, &stack, ast.initial_stmts.items));
        for (ast.paths.items) |*pd| {
            for (@constCast(pd.routines)) |*r| r.body = try self.expand_body(dialogues, &stack, r.body);
        }
        const out = try self.allocator.alloc(DialogueDecl, dialogues.len);
        for (dialogues, out) |d, *o| {
            try stack.append(self.allocator, d.name);
            o.* = d;
            o.body = try self.expand_body(dialogues, &stack, d.body);
            _ = stack.pop();
        }
        ast.dialogues = out;
    }

    fn expand_body(self: *Parser, dialogues: []const DialogueDecl, stack: *std.ArrayListUnmanaged([]const u8), stmts: []const Stmt) ![]const Stmt {
        var has = false;
        for (stmts) |st| switch (st) {
            .talk, .choice_block, .if_stmt, .loop_stmt, .interrupt_with => has = true,
            else => {},
        };
        if (!has) return stmts;
        var out = std.array_list.Managed(Stmt).init(self.allocator);
        for (stmts) |st| switch (st) {
            .talk => |t| {
                const d = for (dialogues) |x| {
                    if (std.mem.eql(u8, x.name, t.name)) break x;
                } else {
                    var hints = Suggestions{};
                    for (dialogues) |x| hints.consider(t.name, x.name);
                    self.suggestion = hints.result();
                    const msg = std.fmt.bufPrint(&self.diag_buf, "talk names no dialogue '{s}'; declare it with 'dialogue {s}:'", .{ t.name, t.name }) catch "talk names no such dialogue";
                    self.diagnostic = .{ .line = t.line, .column = 1, .message = msg };
                    return error.UnexpectedToken;
                };
                for (stack.items) |seen| if (std.mem.eql(u8, seen, d.name)) {
                    const msg = std.fmt.bufPrint(&self.diag_buf, "dialogue '{s}' talks round to itself; a 'talk' may not lead back to a dialogue already running", .{d.name}) catch "a dialogue talks round to itself";
                    self.diagnostic = .{ .line = t.line, .column = 1, .message = msg };
                    return error.UnexpectedToken;
                };
                if (t.args.len != d.params.len) {
                    const msg = std.fmt.bufPrint(&self.diag_buf, "dialogue '{s}' takes {d} value(s) and this 'talk' gives {d}", .{ d.name, d.params.len, t.args.len }) catch "talk gives the wrong number of values";
                    self.diagnostic = .{ .line = t.line, .column = 1, .message = msg };
                    return error.UnexpectedToken;
                }
                try stack.append(self.allocator, d.name);
                if (d.params.len > 0) try out.append(.{ .bind = .{ .params = d.params, .args = t.args } });
                try out.appendSlice(try self.expand_body(dialogues, stack, d.body));
                if (d.params.len > 0) try out.append(.{ .unbind = {} });
                _ = stack.pop();
            },
            .choice_block => |cs| {
                const copy = try self.allocator.alloc(DialogueChoice, cs.len);
                for (cs, copy) |c, *o| {
                    o.* = c;
                    o.body = try self.expand_body(dialogues, stack, c.body);
                }
                try out.append(.{ .choice_block = copy });
            },
            .if_stmt => |x| try out.append(.{ .if_stmt = .{ .cond = x.cond, .body = try self.expand_body(dialogues, stack, x.body), .else_body = try self.expand_body(dialogues, stack, x.else_body), .at = x.at } }),
            .loop_stmt => |b| try out.append(.{ .loop_stmt = try self.expand_body(dialogues, stack, b) }),
            .interrupt_with => |x| try out.append(.{ .interrupt_with = .{ .entity = x.entity, .body = try self.expand_body(dialogues, stack, x.body) } }),
            else => try out.append(st),
        };
        return out.toOwnedSlice();
    }

    /// Checks every room block against its scene (D-199 item 4): the scene is declared with
    /// `scene <Name>:`, each `mark` and `prop` line names one the scene lists, every mark and
    /// prop it lists is placed, walkways join two of its marks, and an exit leaves from one of
    /// its marks for a mark of another declared scene.
    fn resolve_rooms(self: *Parser, ast: *AST) !void {
        for (self.room_srcs.items, 0..) |room, i| {
            for (self.room_srcs.items[0..i]) |prior| if (std.mem.eql(u8, prior.scene, room.scene))
                return self.error_at(room.at, "scene '{s}' has two room blocks; a scene has one", .{room.scene});
            const scene = for (ast.scene_defs.items) |*sd| {
                if (std.mem.eql(u8, sd.name, room.scene)) break sd;
            } else return self.error_at(room.at, "room '{s}' names no scene declared with 'scene {s}:'", .{ room.scene, room.scene });
            for (room.places) |place| {
                const listed = if (place.prop) scene.props.items else scene.marks.items;
                if (!contains(listed, place.name))
                    return self.error_at(place.at, "room '{s}' places {s} '{s}', which scene '{s}' does not list under '{s}:'", .{ room.scene, if (place.prop) "prop" else "mark", place.name, room.scene, if (place.prop) "props" else "marks" });
            }
            // A mark has one source of position (D-201): a grid's `place` line or the room block.
            for (room.places) |place| if (!place.prop) if (grid_place(ast, room.scene, place.name)) |gp|
                return self.error_at(place.at, "mark '{s}' is placed twice: here and by grid '{s}' ('place {s} {d} {d}'); give it one position", .{ place.name, gp.grid, place.name, gp.place.x, gp.place.y });
            for (scene.marks.items) |m| if (!placed(room.places, m, false) and grid_place(ast, room.scene, m) == null)
                return self.error_at(room.at, "room '{s}' does not place mark '{s}'; once a scene has a room block, every mark it lists needs a 'mark {s} at <x> <y>' line, or a grid's 'place' line", .{ room.scene, m, m });
            for (scene.props.items) |p| if (!placed(room.places, p, true))
                return self.error_at(room.at, "room '{s}' does not place prop '{s}'; once a scene has a room block, every prop it lists needs a 'prop {s} at <x> <y>' line", .{ room.scene, p, p });
            for (room.walkways) |w| {
                for ([_][]const u8{ w.a, w.b }) |end| if (!contains(scene.marks.items, end))
                    return self.error_at(w.at, "walkway joins '{s}', which is not a mark of scene '{s}'", .{ end, room.scene });
                if (std.mem.eql(u8, w.a, w.b)) return self.error_at(w.at, "a walkway joins two different marks; '{s}' is named twice", .{w.a});
            }
            for (room.exits) |e| {
                if (!contains(scene.marks.items, e.mark))
                    return self.error_at(e.at, "exit leaves from '{s}', which is not a mark of scene '{s}'", .{ e.mark, room.scene });
                if (std.mem.eql(u8, e.to_scene, room.scene)) return self.error_at(e.at, "exit from '{s}' leads to its own scene; an exit goes to another scene", .{e.mark});
                const to = for (ast.scene_defs.items) |*sd| {
                    if (std.mem.eql(u8, sd.name, e.to_scene)) break sd;
                } else return self.error_at(e.at, "exit from '{s}' leads to '{s}', which is not a scene declared with 'scene {s}:'", .{ e.mark, e.to_scene, e.to_scene });
                if (!contains(to.marks.items, e.to_mark))
                    return self.error_at(e.at, "exit from '{s}' arrives at '{s}', which is not a mark of scene '{s}'", .{ e.mark, e.to_mark, e.to_scene });
                for (room.exits) |other| if (other.at.line < e.at.line and std.mem.eql(u8, other.mark, e.mark))
                    return self.error_at(e.at, "mark '{s}' has two exits; a mark leads one way", .{e.mark});
            }
            for (room.starts) |st| {
                if (!contains(scene.cast.items, st.actor))
                    return self.error_at(st.at, "start places '{s}', which scene '{s}' does not list under 'cast:'", .{ st.actor, room.scene });
                if (!contains(scene.marks.items, st.mark))
                    return self.error_at(st.at, "start puts '{s}' on '{s}', which is not a mark of scene '{s}'", .{ st.actor, st.mark, room.scene });
                for (self.room_srcs.items[0 .. i + 1]) |other| for (other.starts) |o| {
                    if (o.at.line < st.at.line and std.mem.eql(u8, o.actor, st.actor))
                        return self.error_at(st.at, "'{s}' has two start marks; an actor starts once", .{st.actor});
                };
            }
        }
        ast.rooms = self.room_srcs.items;
    }

    /// Pairs each scene's `layers:` image with its room's colour lines (P60-02, D-279): the image
    /// is one 320x180 frame, a scene with one has colour lines and a scene with colour lines has
    /// one, every colour is in the image and named once, and a trigger names a prop the scene
    /// lists.
    fn resolve_layers(self: *Parser, ast: *AST) !void {
        var layers: std.ArrayListUnmanaged(LayerBinding) = .empty;
        var scalers: std.ArrayListUnmanaged(ScalerBinding) = .empty;
        var walk_areas: std.ArrayListUnmanaged(WalkAreaBinding) = .empty;
        var walk_tos: std.ArrayListUnmanaged(WalkToBinding) = .empty;
        for (ast.scene_defs.items) |scene| {
            const room: ?RoomDecl = for (ast.rooms) |r| {
                if (std.mem.eql(u8, r.scene, scene.name)) break r;
            } else null;
            if (room) |r| if (r.scale) |sc| try scalers.append(self.allocator, .{ .scene = scene.name, .far_y = sc.far_y, .far_pct = sc.far_pct, .near_y = sc.near_y, .near_pct = sc.near_pct });
            // A room is as wide as its backdrop (D-308): its floor stays inside it.
            const room_w: u16 = if (scene.backdrop) |bt| ast.art.images[try self.image_index(bt, "scene", scene.name)].width else image_mod.ART_WIDTH;
            // A line parsed before the backdrop was known is held to the widest room; here it
            // meets its own room's width.
            if (room) |r| for (r.places) |pl| if (pl.x >= room_w)
                return self.error_at(pl.at, "{s} '{s}' at ({d}, {d}) is outside room '{s}', which is {d} wide (D-308)", .{ if (pl.prop) "prop" else "mark", pl.name, pl.x, pl.y, scene.name, room_w });
            if (room) |r| for (r.walk_tos) |w| if (w.point.x >= room_w)
                return self.error_at(w.at, "walk to '{s}' at ({d}, {d}) is outside room '{s}', which is {d} wide (D-308)", .{ w.prop, w.point.x, w.point.y, scene.name, room_w });
            if (room) |r| for (r.walk_areas) |wa| {
                for (wa.points) |p| if (p.x >= room_w)
                    return self.error_at(wa.at, "walk area corner ({d}, {d}) is outside room '{s}', which is {d} wide (D-308)", .{ p.x, p.y, scene.name, room_w });
                // One area answers to a name in the whole game, so `AreaShut(<Name>)` shuts one
                // area (D-297).
                if (wa.name.len > 0) for (walk_areas.items) |prior| if (std.mem.eql(u8, prior.name, wa.name))
                    return self.error_at(wa.at, "two walk areas are named '{s}'; a name shuts one area", .{wa.name});
                try walk_areas.append(self.allocator, .{ .scene = scene.name, .points = wa.points, .name = wa.name, .facing = wa.facing, .scale = wa.scale, .height = wa.height });
            };
            if (room) |r| for (r.walk_tos) |w| {
                if (!contains(scene.props.items, w.prop))
                    return self.error_at(w.at, "walk to names '{s}', which scene '{s}' does not list under 'props:'", .{ w.prop, scene.name });
                for (walk_tos.items) |prior| if (std.mem.eql(u8, prior.prop, w.prop))
                    return self.error_at(w.at, "'{s}' has a 'walk to' line in two rooms; a prop has one", .{w.prop});
                // On a floor the walk ends on the point, so it must be floor (D-295).
                if (r.walk_areas.len > 0) {
                    const on = for (r.walk_areas) |wa| {
                        if (walk_area_mod.inside(wa.points, w.point.x, w.point.y)) break true;
                    } else false;
                    if (!on) return self.error_at(w.at, "walk to '{s}' at ({d}, {d}) is off room '{s}''s walk areas; put it on the floor", .{ w.prop, w.point.x, w.point.y, scene.name });
                }
                try walk_tos.append(self.allocator, .{ .prop = w.prop, .point = w.point, .facing = w.facing });
            };
            const rules: []const RoomLayerRule = if (room) |r| r.layer_rules else &.{};
            const tok = scene.layers orelse {
                if (rules.len > 0) return self.error_at(rules[0].at, "room '{s}' maps a layer colour, but scene '{s}' names no layer image; add 'layers: <Image>' under the scene", .{ scene.name, scene.name });
                continue;
            };
            const index = try self.image_index(tok, "scene", scene.name);
            const image = ast.art.images[index];
            if (image.width != room_w or image.height != image_mod.ART_HEIGHT or image.frame_count() != 1)
                return self.error_at(tok, "layer image '{s}' of scene '{s}' is {d}x{d}; a layer image is one {d}x{d} frame, the room's size (D-279, D-308)", .{ tok.slice, scene.name, image.width, image.height, room_w, image_mod.ART_HEIGHT });
            if (rules.len == 0) return self.error_at(tok, "scene '{s}' names layer image '{s}', but its room block maps no colours; add 'behind', 'trigger', or 'no-go' lines to 'room {s}:'", .{ scene.name, tok.slice, scene.name });
            if (rules.len > image_mod.MAX_LAYER_RULES) return self.error_at(rules[image_mod.MAX_LAYER_RULES].at, "a layer maps at most {d} colours", .{image_mod.MAX_LAYER_RULES});
            for (rules, 0..) |rule, i| {
                const c = rule.colour;
                for (rules[0..i]) |prior| if (std.meta.eql(prior.colour, c))
                    return self.error_at(rule.at, "colour {d} {d} {d} is mapped twice in room '{s}'; a colour means one thing", .{ c.r, c.g, c.b, scene.name });
                const present = for (image.pixels) |p| {
                    if (p.a != 0 and p.r == c.r and p.g == c.g and p.b == c.b) break true;
                } else false;
                if (!present) return self.error_at(rule.at, "colour {d} {d} {d} is not in layer image '{s}'", .{ c.r, c.g, c.b, tok.slice });
                if (rule.kind == .trigger and !contains(scene.props.items, rule.prop))
                    return self.error_at(rule.at, "trigger names '{s}', which scene '{s}' does not list under 'props:'", .{ rule.prop, scene.name });
            }
            try layers.append(self.allocator, .{ .scene = scene.name, .image = index, .rules = rules });
        }
        ast.art.layers = layers.items;
        ast.art.scalers = scalers.items;
        ast.art.walk_areas = walk_areas.items;
        ast.art.walk_tos = walk_tos.items;
    }

    /// The grid `place` line that puts `mark` in `scene`'s grid, if one does.
    fn grid_place(ast: *const AST, scene: []const u8, mark: []const u8) ?struct { grid: []const u8, place: GridPlaceDecl } {
        for (ast.grids.items) |g| {
            if (!std.mem.eql(u8, g.room, scene)) continue;
            for (g.places) |pl| if (std.mem.eql(u8, pl.mark, mark)) return .{ .grid = g.name, .place = pl };
        }
        return null;
    }

    fn contains(list: []const []const u8, name: []const u8) bool {
        for (list) |item| if (std.mem.eql(u8, item, name)) return true;
        return false;
    }

    fn placed(places: []const RoomPlace, name: []const u8, prop: bool) bool {
        for (places) |p| if (p.prop == prop and std.mem.eql(u8, p.name, name)) return true;
        return false;
    }

    /// A name in a room line: quoted and taken whole, or words on this line up to `stop` (or
    /// up to `to`, which is a keyword), joined by single spaces.
    fn take_room_name(self: *Parser, stop: []const u8) ![]const u8 {
        const line = self.current.line;
        if (self.current.tag == .string_literal) return (try self.expect(.string_literal)).slice;
        var buf = std.array_list.Managed(u8).init(self.allocator);
        while (self.current.line == line and (self.current.tag == .identifier or self.current.tag == .number)) {
            if (std.mem.eql(u8, self.current.slice, stop)) break;
            if (buf.items.len > 0) try buf.append(' ');
            try buf.appendSlice(self.current.slice);
            try self.advance();
        }
        if (buf.items.len == 0) return self.set_error("expected a name, found '{s}'", .{self.current.slice});
        return buf.toOwnedSlice();
    }

    /// `room <Scene>:` and its lines (P47-11, D-199); `start` is the consumed `room`.
    fn parse_room(self: *Parser, start: Token) !void {
        const scene = try self.parse_name();
        if (self.current.tag != .colon) return self.error_at(self.current, "room '{s}' expects ':' and its lines below it", .{scene});
        try self.advance();
        _ = try self.expect(.indent);
        var places: std.ArrayListUnmanaged(RoomPlace) = .empty;
        var walkways: std.ArrayListUnmanaged(RoomWalkway) = .empty;
        var exits: std.ArrayListUnmanaged(RoomExit) = .empty;
        var starts: std.ArrayListUnmanaged(RoomStart) = .empty;
        var layer_rules: std.ArrayListUnmanaged(RoomLayerRule) = .empty;
        var scale: ?RoomScale = null;
        var walk_areas: std.ArrayListUnmanaged(RoomWalkArea) = .empty;
        var walk_tos: std.ArrayListUnmanaged(RoomWalkTo) = .empty;
        var end_line: u32 = @intCast(start.line);
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const at = self.current;
            end_line = @max(end_line, @as(u32, @intCast(at.line)));
            const word = at.slice;
            try self.advance();
            if (at.tag == .identifier and (std.mem.eql(u8, word, "mark") or std.mem.eql(u8, word, "prop"))) {
                const name = try self.take_room_name("at");
                if (!std.mem.eql(u8, self.current.slice, "at") or self.current.line != at.line)
                    return self.error_at(at, "{s} '{s}' expects 'at <x> <y>' in art pixels", .{ word, name });
                try self.advance();
                var v: [2]u32 = undefined;
                for (&v) |*n| {
                    if (self.current.tag != .number or self.current.line != at.line)
                        return self.error_at(at, "{s} '{s}' expects 'at <x> <y>' in art pixels", .{ word, name });
                    n.* = try self.take_u32();
                }
                if (v[0] >= image_mod.MAX_ROOM_WIDTH or v[1] >= image_mod.ART_HEIGHT)
                    return self.error_at(at, "{s} '{s}' at ({d}, {d}) is outside the widest room, {d}x{d} (D-308)", .{ word, name, v[0], v[1], image_mod.MAX_ROOM_WIDTH, image_mod.ART_HEIGHT });
                const prop = std.mem.eql(u8, word, "prop");
                for (places.items) |prior| if (prior.prop == prop and std.mem.eql(u8, prior.name, name))
                    return self.error_at(at, "room '{s}' places {s} '{s}' twice", .{ scene, word, name });
                try places.append(self.allocator, .{ .name = name, .x = v[0], .y = v[1], .prop = prop, .at = at });
            } else if (at.tag == .identifier and std.mem.eql(u8, word, "area") and self.current.line == at.line) {
                try self.parse_area();
            } else if (at.tag == .identifier and std.mem.eql(u8, word, "walkway")) {
                const a = try self.take_room_name("");
                if (self.current.tag != .kw_to or self.current.line != at.line) return self.error_at(at, "walkway expects '<mark> to <mark>'", .{});
                try self.advance();
                const b = try self.take_room_name("");
                try walkways.append(self.allocator, .{ .a = a, .b = b, .at = at });
            } else if (at.tag == .identifier and std.mem.eql(u8, word, "exit")) {
                const mark = try self.take_room_name("");
                if (self.current.tag != .kw_to or self.current.line != at.line) return self.error_at(at, "exit expects '<mark> to <scene> at <mark>'", .{});
                try self.advance();
                const to_scene = try self.take_room_name("at");
                if (!std.mem.eql(u8, self.current.slice, "at") or self.current.line != at.line) return self.error_at(at, "exit expects '<mark> to <scene> at <mark>'", .{});
                try self.advance();
                const to_mark = try self.take_room_name("");
                try exits.append(self.allocator, .{ .mark = mark, .to_scene = to_scene, .to_mark = to_mark, .at = at });
            } else if (at.tag == .identifier and std.mem.eql(u8, word, "start") and self.current.line == at.line) {
                const actor = try self.take_room_name("at");
                if (!std.mem.eql(u8, self.current.slice, "at") or self.current.line != at.line) return self.error_at(at, "start expects '<actor> at <mark>'", .{});
                try self.advance();
                const mark = try self.take_room_name("");
                try starts.append(self.allocator, .{ .actor = actor, .mark = mark, .at = at });
            } else if (at.tag == .identifier and self.current.line == at.line and self.current.tag == .number and
                (std.mem.eql(u8, word, "behind") or std.mem.eql(u8, word, "trigger") or std.mem.eql(u8, word, "no-go")))
            {
                try layer_rules.append(self.allocator, try self.parse_layer_rule(at));
            } else if (at.tag == .identifier and std.mem.eql(u8, word, "scale") and self.current.line == at.line and self.current.tag == .number) {
                if (scale != null) return self.error_at(at, "room '{s}' has two 'scale' lines; a room has one", .{scene});
                scale = try self.parse_room_scale(at);
            } else if (at.tag == .kw_walk and self.current.line == at.line and std.mem.eql(u8, self.current.slice, "area")) {
                try self.advance();
                if (walk_areas.items.len == image_mod.MAX_WALK_AREAS) return self.error_at(at, "room '{s}' has more than {d} 'walk area' lines", .{ scene, image_mod.MAX_WALK_AREAS });
                try walk_areas.append(self.allocator, try self.parse_walk_area(at));
            } else if (at.tag == .kw_walk and self.current.line == at.line and self.current.tag == .kw_to) {
                try self.advance();
                const w = try self.parse_walk_to(at);
                for (walk_tos.items) |prior| if (std.mem.eql(u8, prior.prop, w.prop))
                    return self.error_at(at, "room '{s}' has two 'walk to' lines for '{s}'; a prop has one", .{ scene, w.prop });
                try walk_tos.append(self.allocator, w);
            } else return self.error_at(at, "a room line is 'mark', 'prop', 'area', 'walkway', 'exit', 'start', 'behind', 'trigger', 'no-go', 'scale', 'walk area', or 'walk to'; found '{s}'", .{word});
            if (self.current.line == at.line and self.current.tag != .dedent and self.current.tag != .eof)
                return self.set_error("unexpected '{s}' at the end of a room line", .{self.current.slice});
        }
        _ = try self.expect(.dedent);
        try self.room_srcs.append(self.allocator, .{ .scene = scene, .at = start, .end_line = end_line, .places = places.items, .walkways = walkways.items, .exits = exits.items, .starts = starts.items, .layer_rules = layer_rules.items, .scale = scale, .walk_areas = walk_areas.items, .walk_tos = walk_tos.items });
    }

    /// `walk area [<Name>:] <x> <y>, <x> <y>, ... [facing <Direction>] [scale <percent> at <y>
    /// to <percent> at <y>] [height <N>]` (P60-05, D-282; P62-03, D-297; P64-03, D-309), `at`
    /// the consumed `walk`: an optional name and colon, at least three corners in art pixels,
    /// separated by commas, then an optional facing, scale, and height, on one line.
    fn parse_walk_area(self: *Parser, at: Token) !RoomWalkArea {
        const shape = "'walk area' expects 'walk area <x> <y>, <x> <y>, <x> <y>' with at least three corners in art pixels";
        var name: []const u8 = "";
        if (self.current.tag == .identifier and self.current.line == at.line) {
            name = self.current.slice;
            try self.advance();
            if (self.current.tag != .colon or self.current.line != at.line)
                return self.error_at(at, "a named walk area expects 'walk area <Name>: <x> <y>, ...'", .{});
            try self.advance();
        }
        var points: std.ArrayListUnmanaged(image_mod.ArtPoint) = .empty;
        while (true) {
            var v: [2]u32 = undefined;
            for (&v) |*n| {
                if (self.current.tag != .number or self.current.line != at.line) return self.error_at(at, shape, .{});
                n.* = try self.take_u32();
            }
            if (v[0] >= image_mod.MAX_ROOM_WIDTH or v[1] >= image_mod.ART_HEIGHT)
                return self.error_at(at, "walk area corner ({d}, {d}) is outside the widest room, {d}x{d} (D-308)", .{ v[0], v[1], image_mod.MAX_ROOM_WIDTH, image_mod.ART_HEIGHT });
            if (points.items.len == image_mod.MAX_WALK_POINTS) return self.error_at(at, "a walk area has at most {d} corners", .{image_mod.MAX_WALK_POINTS});
            try points.append(self.allocator, .{ .x = @intCast(v[0]), .y = @intCast(v[1]) });
            if (self.current.tag != .comma or self.current.line != at.line) break;
            try self.advance();
        }
        if (points.items.len < 3) return self.error_at(at, shape, .{});
        var facing: ?image_mod.Direction = null;
        if (self.current.line == at.line and std.mem.eql(u8, self.current.slice, "facing")) {
            try self.advance();
            if (self.current.line != at.line or self.current.tag != .identifier)
                return self.error_at(at, "'facing' expects a direction: Up, Down, Left, Right, UpLeft, UpRight, DownLeft, or DownRight", .{});
            facing = image_mod.Direction.from_entity_name(self.current.slice) orelse
                return self.error_at(self.current, "'{s}' is no direction; use Up, Down, Left, Right, UpLeft, UpRight, DownLeft, or DownRight", .{self.current.slice});
            try self.advance();
        }
        var scale: ?RoomScale = null;
        if (self.current.line == at.line and std.mem.eql(u8, self.current.slice, "scale")) {
            const scale_at = self.current;
            try self.advance();
            scale = try self.parse_room_scale(scale_at);
        }
        var height: i16 = 0;
        if (self.current.line == at.line and std.mem.eql(u8, self.current.slice, "height")) {
            try self.advance();
            const range = "'height' expects a whole number of art pixels from {d} (below the floor) to {d} (above it)";
            if (self.current.line != at.line or self.current.tag != .number)
                return self.error_at(at, range, .{ height_mod.MIN_HEIGHT, height_mod.MAX_HEIGHT });
            const tok = self.current;
            const n = try self.take_i32();
            if (n < height_mod.MIN_HEIGHT or n > height_mod.MAX_HEIGHT)
                return self.error_at(tok, range, .{ height_mod.MIN_HEIGHT, height_mod.MAX_HEIGHT });
            height = @intCast(n);
        }
        return .{ .points = points.items, .name = name, .facing = facing, .scale = scale, .height = height, .at = at };
    }

    /// `walk to <Prop> at <x> <y> [facing <Direction>]` (P62-02, D-295), `at` the consumed `walk`
    /// with `to` consumed too. The direction is one a `Faces` fact names: `Up`, `Down`, `Left`,
    /// `Right`, `UpLeft`, `UpRight`, `DownLeft`, or `DownRight`.
    fn parse_walk_to(self: *Parser, at: Token) !RoomWalkTo {
        const shape = "'walk to' expects 'walk to <Prop> at <x> <y>' in art pixels, then optionally 'facing <Direction>'";
        if (self.current.line != at.line) return self.error_at(at, shape, .{});
        const prop = try self.take_room_name("at");
        if (!std.mem.eql(u8, self.current.slice, "at") or self.current.line != at.line) return self.error_at(at, shape, .{});
        try self.advance();
        var v: [2]u32 = undefined;
        for (&v) |*n| {
            if (self.current.tag != .number or self.current.line != at.line) return self.error_at(at, shape, .{});
            n.* = try self.take_u32();
        }
        if (v[0] >= image_mod.MAX_ROOM_WIDTH or v[1] >= image_mod.ART_HEIGHT)
            return self.error_at(at, "walk to '{s}' at ({d}, {d}) is outside the widest room, {d}x{d} (D-308)", .{ prop, v[0], v[1], image_mod.MAX_ROOM_WIDTH, image_mod.ART_HEIGHT });
        var facing: ?image_mod.Direction = null;
        if (self.current.line == at.line and std.mem.eql(u8, self.current.slice, "facing")) {
            try self.advance();
            if (self.current.line != at.line or self.current.tag != .identifier)
                return self.error_at(at, "'facing' expects a direction: Up, Down, Left, Right, UpLeft, UpRight, DownLeft, or DownRight", .{});
            facing = image_mod.Direction.from_entity_name(self.current.slice) orelse
                return self.error_at(self.current, "'{s}' is no direction; use Up, Down, Left, Right, UpLeft, UpRight, DownLeft, or DownRight", .{self.current.slice});
            try self.advance();
        }
        return .{ .prop = prop, .point = .{ .x = @intCast(v[0]), .y = @intCast(v[1]) }, .facing = facing, .at = at };
    }

    /// `scale <percent> at <y> to <percent> at <y>` (P60-03, D-280), `at` the consumed `scale`.
    fn parse_room_scale(self: *Parser, at: Token) !RoomScale {
        const shape = "'scale' expects 'scale <percent> at <y> to <percent> at <y>'";
        var pct: [2]u32 = undefined;
        var row: [2]u32 = undefined;
        for (0..2) |i| {
            if (i == 1) {
                if (self.current.tag != .kw_to or self.current.line != at.line) return self.error_at(at, shape, .{});
                try self.advance();
            }
            if (self.current.tag != .number or self.current.line != at.line) return self.error_at(at, shape, .{});
            const ptok = self.current;
            pct[i] = try self.take_u32();
            if (pct[i] < image_mod.MIN_SCALE or pct[i] > image_mod.MAX_SCALE)
                return self.error_at(ptok, "a scale of {d} percent is outside {d} to {d}", .{ pct[i], image_mod.MIN_SCALE, image_mod.MAX_SCALE });
            if (!std.mem.eql(u8, self.current.slice, "at") or self.current.line != at.line) return self.error_at(at, shape, .{});
            try self.advance();
            if (self.current.tag != .number or self.current.line != at.line) return self.error_at(at, shape, .{});
            const ytok = self.current;
            row[i] = try self.take_u32();
            if (row[i] >= image_mod.ART_HEIGHT) return self.error_at(ytok, "row {d} is outside the {d}x{d} art", .{ row[i], image_mod.ART_WIDTH, image_mod.ART_HEIGHT });
        }
        if (row[0] == row[1]) return self.error_at(at, "a scale's two rows must differ; both are {d}", .{row[0]});
        const far: usize = if (row[0] < row[1]) 0 else 1;
        const near = 1 - far;
        return .{ .far_y = @intCast(row[far]), .far_pct = @intCast(pct[far]), .near_y = @intCast(row[near]), .near_pct = @intCast(pct[near]), .at = at };
    }

    /// One layer colour line (P60-02, D-279), `at` the consumed `behind`, `trigger`, or `no-go`:
    /// three colour numbers, then `at <y>` for `behind` or `: <Prop>` for `trigger`.
    fn parse_layer_rule(self: *Parser, at: Token) !RoomLayerRule {
        const word = at.slice;
        const shape: []const u8 = if (std.mem.eql(u8, word, "behind")) "behind <red> <green> <blue> at <y>" else if (std.mem.eql(u8, word, "trigger")) "trigger <red> <green> <blue>: <Prop>" else "no-go <red> <green> <blue>";
        var rgb: [3]u8 = undefined;
        for (&rgb) |*c| {
            if (self.current.tag != .number or self.current.line != at.line) return self.error_at(at, "'{s}' expects '{s}'", .{ word, shape });
            const tok = self.current;
            const v = try self.take_u32();
            if (v > 255) return self.error_at(tok, "colour value {d} is past 255", .{v});
            c.* = @intCast(v);
        }
        var rule = RoomLayerRule{ .kind = .no_go, .colour = .{ .r = rgb[0], .g = rgb[1], .b = rgb[2] }, .at = at };
        if (std.mem.eql(u8, word, "behind")) {
            rule.kind = .behind;
            if (!std.mem.eql(u8, self.current.slice, "at") or self.current.line != at.line) return self.error_at(at, "'{s}' expects '{s}'", .{ word, shape });
            try self.advance();
            if (self.current.tag != .number or self.current.line != at.line) return self.error_at(at, "'{s}' expects '{s}'", .{ word, shape });
            const tok = self.current;
            const y = try self.take_u32();
            if (y >= image_mod.ART_HEIGHT) return self.error_at(tok, "baseline y {d} is outside the {d}x{d} art", .{ y, image_mod.ART_WIDTH, image_mod.ART_HEIGHT });
            rule.y = @intCast(y);
        } else if (std.mem.eql(u8, word, "trigger")) {
            rule.kind = .trigger;
            if (self.current.tag != .colon or self.current.line != at.line) return self.error_at(at, "'{s}' expects '{s}'", .{ word, shape });
            try self.advance();
            rule.prop = try self.take_room_name("");
        }
        return rule;
    }

    fn mark_declared(ast: *const AST, name: []const u8) bool {
        for (ast.marks.items) |m| {
            if (std.mem.eql(u8, m, name)) return true;
        }
        for (ast.scene_defs.items) |scene| {
            for (scene.marks.items) |m| {
                if (std.mem.eql(u8, m, name)) return true;
            }
        }
        return false;
    }

    fn take_atom(self: *Parser) ![]const u8 {
        return switch (self.current.tag) {
            .identifier, .string_literal, .number => blk: {
                const value = self.current.slice;
                try self.advance();
                break :blk value;
            },
            else => self.set_error("expected value, found {s} ('{s}')", .{ @tagName(self.current.tag), self.current.slice }),
        };
    }

    fn take_word(self: *Parser, expected: []const u8) !void {
        if (!std.mem.eql(u8, self.current.slice, expected)) {
            var hints = Suggestions{};
            hints.consider(self.current.slice, expected);
            self.suggestion = hints.result();
            return self.set_error("expected '{s}', found '{s}'", .{ expected, self.current.slice });
        }
        try self.advance();
    }

    /// `relation R(...)` or `property P(...) [from A to B]`, at the keyword; `kept` when a
    /// `kept` word came before it (P74-09, D-360).
    fn parse_relation_decl(self: *Parser, kept: bool) !RelationDecl {
        const is_prop = self.current.tag == .kw_property;
        const line: u32 = @intCast(self.current.line);
        try self.advance();
        const name = (try self.expect(.identifier)).slice;
        _ = try self.expect(.lparen);
        var arity: u8 = 0;
        while (self.current.tag != .rparen and self.current.tag != .eof) {
            if (self.current.tag != .comma) arity +|= 1;
            _ = try self.advance();
        }
        const close = try self.expect(.rparen);
        var range: ?ValueRange = null;
        if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "from") and self.current.line == close.line) {
            range = try self.parse_value_range(is_prop, arity);
        }
        return .{ .name = name, .is_property = is_prop, .arity = arity, .range = range, .kept = kept, .line = line };
    }

    /// `from A to B` after a property's parameters (P74-06, D-357). A negative minimum makes
    /// the values signed, so both bounds must fit an i32; otherwise the maximum may reach
    /// 4,294,967,295, the largest value a fact holds.
    fn parse_value_range(self: *Parser, is_property: bool, arity: u8) !ValueRange {
        const from = self.current;
        if (!is_property or arity != 2) return self.error_at(from, "a range belongs on a property with a subject and a value: property Rel(subject, value) from 0 to 100", .{});
        try self.advance();
        const min_tok = try self.expect(.number);
        _ = try self.expect(.kw_to);
        const max_tok = try self.expect(.number);
        const min = std.fmt.parseInt(i64, min_tok.slice, 10) catch return self.error_at(min_tok, "invalid integer '{s}'", .{min_tok.slice});
        const max = std.fmt.parseInt(i64, max_tok.slice, 10) catch return self.error_at(max_tok, "invalid integer '{s}'", .{max_tok.slice});
        if (min > max) return self.error_at(max_tok, "a range runs from its lower bound to its higher one; {d} is below {d}", .{ max, min });
        if (min < 0) {
            if (min < std.math.minInt(i32)) return self.error_at(min_tok, "a range below 0 reaches at most -2147483648", .{});
            if (max > std.math.maxInt(i32)) return self.error_at(max_tok, "a range below 0 reaches at most 2147483647", .{});
        } else if (max > std.math.maxInt(u32)) return self.error_at(max_tok, "a range reaches at most 4294967295", .{});
        return .{ .min = min, .max = max };
    }

    fn take_u32(self: *Parser) !u32 {
        const tok = try self.expect(.number);
        return std.fmt.parseInt(u32, tok.slice, 10) catch self.error_at(tok, "invalid integer '{s}'", .{tok.slice});
    }

    fn take_u64(self: *Parser) !u64 {
        const tok = try self.expect(.number);
        return std.fmt.parseInt(u64, tok.slice, 10) catch self.error_at(tok, "invalid integer '{s}'", .{tok.slice});
    }

    fn take_i32(self: *Parser) !i32 {
        const tok = try self.expect(.number);
        return std.fmt.parseInt(i32, tok.slice, 10) catch self.error_at(tok, "invalid integer '{s}'", .{tok.slice});
    }

    fn take_bool(self: *Parser) !bool {
        const tok = self.current;
        const value = try self.take_atom();
        if (std.mem.eql(u8, value, "true")) return true;
        if (std.mem.eql(u8, value, "false")) return false;
        return self.error_at(tok, "expected true or false, found '{s}'", .{value});
    }

    fn take_optional_name(self: *Parser) !?[]const u8 {
        const value = try self.take_atom();
        return if (std.mem.eql(u8, value, "none")) null else value;
    }

    /// Skips one comma on `line`, the separator between a labelled row's parts (D-345).
    fn take_comma_on(self: *Parser, line: u32) !void {
        if (self.current.tag == .comma and self.current.line == line) try self.advance();
    }

    /// `N ticks` (or `1 tick`) in a labelled row (D-345).
    fn take_ticks(self: *Parser) !u64 {
        const n = try self.take_u64();
        if (!std.mem.eql(u8, self.current.slice, "ticks") and !std.mem.eql(u8, self.current.slice, "tick"))
            return self.set_error("expected 'ticks' after {d}", .{n});
        try self.advance();
        return n;
    }

    /// Whether the token after the current one is the word `word` on the same line, read
    /// without moving.
    fn peek_word_after_atom(self: *Parser, word: []const u8) bool {
        var lexer = self.lexer.*;
        const next = lexer.next() catch return false;
        return next.line == self.current.line and std.mem.eql(u8, next.slice, word);
    }

    /// A member's `need Name starts N[, worsens N][, buys from Name]` (D-345): a part left out
    /// is the society need's own, as `none` is in the positional row.
    fn parse_labelled_member_need(self: *Parser, line: u32) !SocietyMemberNeedDecl {
        const name = try self.take_atom();
        try self.take_word("starts");
        var out = SocietyMemberNeedDecl{ .name = name, .value = try self.take_u32(), .rate = null, .provider = null };
        while (self.current.line == line and self.current.tag == .comma) {
            try self.advance();
            if (std.mem.eql(u8, self.current.slice, "worsens")) {
                try self.advance();
                if (out.rate != null) return self.set_error("need '{s}' gives 'worsens' twice", .{name});
                out.rate = try self.take_u32();
            } else if (std.mem.eql(u8, self.current.slice, "buys")) {
                try self.advance();
                try self.take_word("from");
                if (out.provider != null) return self.set_error("need '{s}' gives 'buys from' twice", .{name});
                out.provider = try self.take_atom();
            } else return self.set_error("a member's need takes 'worsens N' or 'buys from <Name>', found '{s}'", .{self.current.slice});
        }
        return out;
    }

    const NeedPart = enum { worse, max, worsens, at_rest, seeks, trade, price, relief, floor, steals, theft_relief, theft_floor, item, stay, restore, until, activity, state, verb };

    fn need_part(word: []const u8, on_steal_line: bool) ?NeedPart {
        if (std.mem.eql(u8, word, "relief")) return if (on_steal_line) .theft_relief else .relief;
        if (std.mem.eql(u8, word, "floor")) return if (on_steal_line) .theft_floor else .floor;
        if (std.mem.eql(u8, word, "never")) return .steals;
        if (std.mem.eql(u8, word, "at")) return .at_rest;
        const part = std.meta.stringToEnum(NeedPart, word) orelse return null;
        return switch (part) {
            .theft_relief, .theft_floor, .at_rest => null,
            else => part,
        };
    }

    /// A society's `need Name:` block (P73-07, D-345): labelled parts, in any order, each once,
    /// separated by commas or lines. `relief` and `floor` on a `steals past N` line are the
    /// theft's; elsewhere they are the trade's. Every number the positional row holds is required;
    /// `unaware` is written when true, and `never steals` stands for `none`.
    fn parse_labelled_need(self: *Parser, name: []const u8) !SocietyNeedDecl {
        const head = self.current;
        try self.advance(); // :
        _ = try self.expect(.indent);
        var have: std.EnumSet(NeedPart) = .empty;
        var n = std.EnumArray(NeedPart, u32).initFill(0);
        var worse: []const u8 = "";
        var provider: ?[]const u8 = null;
        var critical: ?u32 = null;
        var place: []const u8 = "";
        var item: []const u8 = "";
        var activity: []const u8 = "";
        var state: []const u8 = "";
        var verb: []const u8 = "";
        var unaware = false;
        var steal_line: u32 = 0;
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            if (self.current.tag == .comma or self.current.tag == .colon) {
                try self.advance();
                continue;
            }
            const tok = self.current;
            try self.advance();
            if (std.mem.eql(u8, tok.slice, "unaware")) {
                unaware = true;
                continue;
            }
            const part = need_part(tok.slice, tok.line == steal_line) orelse return self.error_at(tok, "need '{s}' has no part '{s}'", .{ name, tok.slice });
            if (have.contains(part)) return self.error_at(tok, "need '{s}' gives '{s}' twice", .{ name, tok.slice });
            have.insert(part);
            switch (part) {
                .worse => {
                    worse = try self.take_atom();
                    if (!std.mem.eql(u8, worse, "high") and !std.mem.eql(u8, worse, "low")) return self.error_at(tok, "'worse' is 'high' or 'low'", .{});
                },
                .seeks => {
                    try self.take_word("at");
                    n.set(.seeks, try self.take_u32());
                },
                .at_rest => {
                    try self.take_word("rest");
                    n.set(.at_rest, try self.take_u32());
                },
                .trade => {
                    try self.take_word("from");
                    provider = try self.take_optional_name();
                },
                .steals => if (std.mem.eql(u8, tok.slice, "never")) {
                    try self.take_word("steals");
                    have.insert(.theft_relief);
                    have.insert(.theft_floor);
                } else {
                    try self.take_word("past");
                    critical = try self.take_u32();
                    steal_line = @intCast(tok.line);
                },
                .stay => {
                    try self.take_word("at");
                    place = try self.take_atom();
                },
                .item => item = try self.take_atom(),
                .activity => activity = try self.take_atom(),
                .state => state = try self.take_atom(),
                .verb => verb = try self.take_atom(),
                else => n.set(part, try self.take_u32()),
            }
        }
        _ = try self.expect(.dedent);
        const trade = have.contains(.trade);
        if (trade == have.contains(.stay)) return self.error_at(head, "need '{s}' needs one of 'trade from <Name>' or 'stay at <Place>'", .{name});
        const parts: []const NeedPart = if (trade)
            &.{ .worse, .max, .worsens, .at_rest, .seeks, .price, .relief, .floor, .steals, .theft_relief, .theft_floor, .item }
        else
            &.{ .worse, .max, .worsens, .at_rest, .seeks, .restore, .until, .activity, .state, .verb };
        for (parts) |part| if (!have.contains(part)) {
            const label = switch (part) {
                .theft_relief => "relief' on the 'steals past N' line",
                .theft_floor => "floor' on the 'steals past N' line",
                .steals => "steals past N' or 'never steals",
                .seeks => "seeks at N",
                .at_rest => "at rest N",
                else => @tagName(part),
            };
            return self.error_at(head, "need '{s}' is missing '{s}'", .{ name, label });
        };
        if (!trade and (have.contains(.price) or have.contains(.relief) or have.contains(.floor) or have.contains(.steals) or have.contains(.item)))
            return self.error_at(head, "need '{s}' stays, so it takes no trade parts", .{name});
        if (trade and (have.contains(.restore) or have.contains(.until) or have.contains(.activity) or have.contains(.state) or have.contains(.verb) or unaware))
            return self.error_at(head, "need '{s}' trades, so it takes no stay parts", .{name});
        return .{
            .name = name,
            .worse = worse,
            .max = n.get(.max),
            .rate = n.get(.worsens),
            .resting_rate = n.get(.at_rest),
            .seek = n.get(.seeks),
            .satisfy = if (trade) .{ .trade = .{ .provider = provider, .price = n.get(.price), .relief = n.get(.relief), .floor = n.get(.floor), .critical = critical, .theft_relief = n.get(.theft_relief), .theft_floor = n.get(.theft_floor), .item = item } } else .{ .stay = .{ .at = place, .restore = n.get(.restore), .until = n.get(.until), .activity = activity, .unaware = unaware, .state = state, .verb = verb } },
        };
    }

    fn take_line_names(self: *Parser, line: u32) ![]const []const u8 {
        var names = std.array_list.Managed([]const u8).init(self.allocator);
        while (self.current.line == line and self.current.tag != .dedent and self.current.tag != .eof) {
            if (self.current.tag == .comma) {
                try self.advance();
                continue;
            }
            try names.append(try self.take_atom());
        }
        return try names.toOwnedSlice();
    }

    /// P32-22 declaration grammar. Values are positional so every field is explicit and package
    /// serialization has one canonical representation; nested member lines hold per-member data.
    fn parse_society_decl(self: *Parser) !SocietyDecl {
        try self.advance(); // society
        const name = try self.take_atom();
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);

        var needs = std.array_list.Managed(SocietyNeedDecl).init(self.allocator);
        var members = std.array_list.Managed(SocietyMemberDecl).init(self.allocator);
        var friends = std.array_list.Managed([2][]const u8).init(self.allocator);
        var enforcer: ?[]const u8 = null;
        var holding: ?[]const u8 = null;
        var gathering: ?[]const u8 = null;
        var flight_to: ?[]const u8 = null;
        var flight_then: ?[]const u8 = null;
        var flight_every: u64 = 4;
        var radii = [4]i32{ 14, 12, 15, 14 };
        var grudge_ticks = [2]u64{ 60, 50 };
        var warrant_priority: u16 = 10;
        var currency_unit: []const u8 = "g";
        var relations = (SocietyDecl{ .name = "", .needs = &.{}, .members = &.{}, .enforcer = null, .holding = null, .gathering = "", .flight_to = "", .flight_then = null, .flight_every = 4, .friends = &.{} }).relations;

        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const directive = self.current.slice;
            if (std.mem.eql(u8, directive, "need")) {
                try self.advance();
                const need_name = try self.take_atom();
                if (self.current.tag == .colon) {
                    try needs.append(try self.parse_labelled_need(need_name));
                    continue;
                }
                const worse = try self.take_atom();
                const max = try self.take_u32();
                const rate = try self.take_u32();
                const resting_rate = try self.take_u32();
                const seek = try self.take_u32();
                const kind = try self.take_atom();
                if (std.mem.eql(u8, kind, "trade")) {
                    try needs.append(.{
                        .name = need_name,
                        .worse = worse,
                        .max = max,
                        .rate = rate,
                        .resting_rate = resting_rate,
                        .seek = seek,
                        .satisfy = .{ .trade = .{
                            .provider = try self.take_optional_name(),
                            .price = try self.take_u32(),
                            .relief = try self.take_u32(),
                            .floor = try self.take_u32(),
                            .critical = blk: {
                                const value = try self.take_optional_name();
                                break :blk if (value) |v| std.fmt.parseInt(u32, v, 10) catch return self.set_error("invalid critical value '{s}'", .{v}) else null;
                            },
                            .theft_relief = try self.take_u32(),
                            .theft_floor = try self.take_u32(),
                            .item = try self.take_atom(),
                        } },
                    });
                } else if (std.mem.eql(u8, kind, "stay")) {
                    try needs.append(.{
                        .name = need_name,
                        .worse = worse,
                        .max = max,
                        .rate = rate,
                        .resting_rate = resting_rate,
                        .seek = seek,
                        .satisfy = .{ .stay = .{
                            .at = try self.take_atom(),
                            .restore = try self.take_u32(),
                            .until = try self.take_u32(),
                            .activity = try self.take_atom(),
                            .unaware = try self.take_bool(),
                            .state = try self.take_atom(),
                            .verb = try self.take_atom(),
                        } },
                    });
                } else return self.set_error("society need '{s}' must use trade or stay", .{need_name});
            } else if (std.mem.eql(u8, directive, "member")) {
                try self.advance();
                const member_name = try self.take_atom();
                // `member Name:` takes `gold N` and `idle Activity` as lines of its own (D-345).
                const labelled = self.current.tag == .colon;
                var gold: ?u32 = null;
                var idle: ?[]const u8 = null;
                if (!labelled) {
                    gold = try self.take_u32();
                    idle = try self.take_atom();
                }
                const header = self.current;
                _ = try self.expect(.colon);
                _ = try self.expect(.indent);
                var member_needs = std.array_list.Managed(SocietyMemberNeedDecl).init(self.allocator);
                var routine_activity: ?[]const u8 = null;
                var stops: []const []const u8 = &.{};
                var period: u64 = 1;
                var work: ?SocietyWorkDecl = null;
                var merchant: ?SocietyMerchantDecl = null;
                var broadcaster = false;
                var member_enforcer = false;
                var owns: []const []const u8 = &.{};
                var carries: []const []const u8 = &.{};
                while (self.current.tag != .dedent and self.current.tag != .eof) {
                    const member_directive = self.current.slice;
                    const line = self.current.line;
                    try self.advance();
                    if (labelled and (std.mem.eql(u8, member_directive, "gold") or std.mem.eql(u8, member_directive, "idle"))) {
                        // `gold N` and `idle Activity`, on one line with a comma or on two.
                        var word = member_directive;
                        while (true) {
                            if (std.mem.eql(u8, word, "gold")) {
                                if (gold != null) return self.set_error("member '{s}' gives 'gold' twice", .{member_name});
                                gold = try self.take_u32();
                            } else if (std.mem.eql(u8, word, "idle")) {
                                if (idle != null) return self.set_error("member '{s}' gives 'idle' twice", .{member_name});
                                idle = try self.take_atom();
                            } else return self.set_error("expected 'gold' or 'idle', found '{s}'", .{word});
                            if (self.current.tag != .comma or self.current.line != line) break;
                            try self.advance();
                            word = self.current.slice;
                            try self.advance();
                        }
                    } else if (std.mem.eql(u8, member_directive, "need") and self.peek_word_after_atom("starts")) {
                        try member_needs.append(try self.parse_labelled_member_need(line));
                    } else if (std.mem.eql(u8, member_directive, "need")) {
                        try member_needs.append(.{ .name = try self.take_atom(), .value = try self.take_u32(), .rate = blk: {
                            const v = try self.take_optional_name();
                            break :blk if (v) |text| std.fmt.parseInt(u32, text, 10) catch return self.set_error("invalid member need rate '{s}'", .{text}) else null;
                        }, .provider = try self.take_optional_name() });
                    } else if (std.mem.eql(u8, member_directive, "routine") and
                        (std.mem.eql(u8, self.current.slice, "every") or self.peek_word_after_atom("every")))
                    {
                        // `routine [Activity] every N ticks at Stop, Stop` (D-345).
                        routine_activity = if (std.mem.eql(u8, self.current.slice, "every")) null else try self.take_atom();
                        try self.take_word("every");
                        period = try self.take_ticks();
                        try self.take_word("at");
                        stops = try self.take_line_names(line);
                    } else if (std.mem.eql(u8, member_directive, "routine")) {
                        routine_activity = try self.take_optional_name();
                        period = try self.take_u64();
                        stops = try self.take_line_names(line);
                    } else if (std.mem.eql(u8, member_directive, "work") and std.mem.eql(u8, self.current.slice, "at")) {
                        // `work at Place every N ticks, earns N[, restocks]` (D-345).
                        try self.advance();
                        const at = try self.take_atom();
                        try self.take_word("every");
                        const every = try self.take_ticks();
                        try self.take_comma_on(line);
                        try self.take_word("earns");
                        const earn = try self.take_u32();
                        try self.take_comma_on(line);
                        var restock = false;
                        if (self.current.line == line and std.mem.eql(u8, self.current.slice, "restocks")) {
                            try self.advance();
                            restock = true;
                        }
                        work = .{ .at = at, .every = every, .earn = earn, .restock = restock };
                    } else if (std.mem.eql(u8, member_directive, "work")) {
                        work = .{ .at = try self.take_atom(), .every = try self.take_u64(), .earn = try self.take_u32(), .restock = try self.take_bool() };
                    } else if (std.mem.eql(u8, member_directive, "merchant")) {
                        merchant = .{ .post = try self.take_atom(), .goods = try self.take_atom() };
                    } else if (std.mem.eql(u8, member_directive, "broadcaster")) {
                        broadcaster = true;
                    } else if (std.mem.eql(u8, member_directive, "enforcer")) {
                        member_enforcer = true;
                    } else if (std.mem.eql(u8, member_directive, "owns")) {
                        owns = try self.take_line_names(line);
                    } else if (std.mem.eql(u8, member_directive, "carries")) {
                        carries = try self.take_line_names(line);
                    } else return self.set_error("unknown society member directive '{s}'", .{member_directive});
                }
                _ = try self.expect(.dedent);
                if (gold == null) return self.error_at(header, "member '{s}' is missing 'gold N'", .{member_name});
                if (idle == null) return self.error_at(header, "member '{s}' is missing 'idle <Activity>'", .{member_name});
                try members.append(.{ .name = member_name, .gold = gold.?, .idle = idle.?, .needs = try member_needs.toOwnedSlice(), .routine_activity = routine_activity, .stops = stops, .period = period, .work = work, .merchant = merchant, .broadcaster = broadcaster, .enforcer = member_enforcer, .owns = owns, .carries = carries });
            } else {
                try self.advance();
                if (std.mem.eql(u8, directive, "enforcer")) enforcer = try self.take_optional_name() else if (std.mem.eql(u8, directive, "holding")) holding = try self.take_optional_name() else if (std.mem.eql(u8, directive, "gathering")) gathering = try self.take_atom() else if (std.mem.eql(u8, directive, "flight") and self.current.tag == .kw_to) {
                    // `flight to Place [then Place] every N ticks` (D-345).
                    const line = self.current.line;
                    try self.advance();
                    flight_to = try self.take_atom();
                    try self.take_comma_on(line);
                    flight_then = null;
                    if (std.mem.eql(u8, self.current.slice, "then")) {
                        try self.advance();
                        flight_then = try self.take_atom();
                        try self.take_comma_on(line);
                    }
                    try self.take_word("every");
                    flight_every = try self.take_ticks();
                } else if (std.mem.eql(u8, directive, "flight")) {
                    flight_to = try self.take_atom();
                    flight_then = try self.take_optional_name();
                    flight_every = try self.take_u64();
                } else if (std.mem.eql(u8, directive, "friend")) {
                    try friends.append(.{ try self.take_atom(), try self.take_atom() });
                } else if (std.mem.eql(u8, directive, "radii")) {
                    for (&radii) |*value| value.* = try self.take_i32();
                } else if (std.mem.eql(u8, directive, "grudges")) {
                    grudge_ticks = .{ try self.take_u64(), try self.take_u64() };
                } else if (std.mem.eql(u8, directive, "priority")) {
                    const val = try self.take_u32();
                    if (val > std.math.maxInt(u16)) return self.set_error("priority {d} exceeds {d}", .{ val, std.math.maxInt(u16) });
                    warrant_priority = @intCast(val);
                } else if (std.mem.eql(u8, directive, "currency")) {
                    currency_unit = try self.take_atom();
                } else if (std.mem.eql(u8, directive, "relations")) {
                    for (&relations) |*relation| relation.* = try self.take_atom();
                } else return self.set_error("unknown society directive '{s}'", .{directive});
            }
        }
        _ = try self.expect(.dedent);
        if (gathering == null or flight_to == null) return self.set_error("society '{s}' needs gathering and flight directives", .{name});
        return .{ .name = name, .needs = try needs.toOwnedSlice(), .members = try members.toOwnedSlice(), .enforcer = enforcer, .holding = holding, .gathering = gathering.?, .flight_to = flight_to.?, .flight_then = flight_then, .flight_every = flight_every, .friends = try friends.toOwnedSlice(), .radii = radii, .grudge_ticks = grudge_ticks, .warrant_priority = warrant_priority, .currency_unit = currency_unit, .relations = relations };
    }

    fn parse_duel_decl(self: *Parser) !DuelDecl {
        try self.advance(); // duel
        const name = try self.take_atom();
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);
        var pairs = std.array_list.Managed(DuelPairDecl).init(self.allocator);
        var tiers = std.array_list.Managed(DuelTierDecl).init(self.allocator);
        var stages = std.array_list.Managed(FatigueStageDecl).init(self.allocator);
        var fallbacks = std.array_list.Managed([]const u8).init(self.allocator);
        var win_at: ?u32 = null;
        var relations = (DuelDecl{ .name = "", .pairs = &.{}, .fallbacks = &.{}, .win_at = null, .tiers = &.{}, .fatigue_count_relation = "Inquiries", .fatigue_calm_label = "calm", .fatigue_stages = &.{} }).relations;
        var count_relation: []const u8 = "Inquiries";
        var calm_label: []const u8 = "calm";
        var deal = std.array_list.Managed([]const u8).init(self.allocator);
        var stumped = std.array_list.Managed(DuelStumpedDecl).init(self.allocator);

        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const directive = self.current.slice;
            const directive_line = self.current.line;
            try self.advance();
            if (std.mem.eql(u8, directive, "pair")) {
                const pair_name = try self.take_atom();
                _ = try self.expect(.colon);
                _ = try self.expect(.indent);
                var challenge: ?[]const u8 = null;
                var reply: ?[]const u8 = null;
                var variants = std.array_list.Managed([]const u8).init(self.allocator);
                while (self.current.tag != .dedent and self.current.tag != .eof) {
                    const field = self.current.slice;
                    try self.advance();
                    if (std.mem.eql(u8, field, "challenge")) challenge = try self.take_atom() else if (std.mem.eql(u8, field, "reply")) reply = try self.take_atom() else if (std.mem.eql(u8, field, "variant")) {
                        const tier = try self.take_u32();
                        if (tier != variants.items.len + 1) return self.set_error("duel variants must declare contiguous tiers starting at 1", .{});
                        try variants.append(try self.take_atom());
                    } else return self.set_error("unknown duel pair field '{s}'", .{field});
                }
                _ = try self.expect(.dedent);
                if (challenge == null or reply == null) return self.set_error("duel pair '{s}' needs challenge and reply", .{pair_name});
                try pairs.append(.{ .name = pair_name, .challenge = challenge.?, .reply = reply.?, .variants = try variants.toOwnedSlice() });
            } else if (std.mem.eql(u8, directive, "fallback")) {
                if (fallbacks.items.len == DUEL_MAX_FALLBACKS) return self.set_error("duel '{s}' has more than {d} fallback lines", .{ name, DUEL_MAX_FALLBACKS });
                try fallbacks.append(try self.take_atom());
            } else if (std.mem.eql(u8, directive, "win")) {
                const value = try self.take_optional_name();
                win_at = if (value) |v| std.fmt.parseInt(u32, v, 10) catch return self.set_error("invalid duel win value '{s}'", .{v}) else null;
            } else if (std.mem.eql(u8, directive, "relations")) {
                for (&relations) |*relation| relation.* = try self.take_atom();
            } else if (std.mem.eql(u8, directive, "deal")) {
                // `deal among <Name>, <Name>...` (D-226).
                if (deal.items.len > 0) return self.set_error("duel '{s}' deals twice", .{name});
                try self.take_word("among");
                while (true) {
                    const who = try self.take_atom();
                    for (deal.items) |prior| if (std.mem.eql(u8, prior, who)) return self.set_error("duel '{s}' deals to '{s}' twice", .{ name, who });
                    if (deal.items.len == duel_mod.MAX_DEAL) return self.set_error("duel '{s}' deals among at most {d} fighters", .{ name, duel_mod.MAX_DEAL });
                    try deal.append(who);
                    if (self.current.tag != .comma or self.current.line != directive_line) break;
                    try self.advance();
                }
            } else if (std.mem.eql(u8, directive, "stumped")) {
                // `stumped <Name>: "line", "line"...` (D-226).
                const who = try self.take_atom();
                for (stumped.items) |prior| if (std.mem.eql(u8, prior.fighter, who)) return self.set_error("duel '{s}' gives '{s}' stumped lines twice", .{ name, who });
                _ = try self.expect(.colon);
                var lines = std.array_list.Managed([]const u8).init(self.allocator);
                while (true) {
                    if (self.current.tag != .string_literal) return self.set_error("stumped '{s}' needs lines in quotes", .{who});
                    if (lines.items.len == duel_mod.MAX_STUMPED_LINES) return self.set_error("stumped '{s}' has more than {d} lines", .{ who, duel_mod.MAX_STUMPED_LINES });
                    try lines.append((try self.expect(.string_literal)).slice);
                    if (self.current.tag != .comma) break;
                    try self.advance();
                }
                try stumped.append(.{ .fighter = who, .lines = try lines.toOwnedSlice() });
            } else if (std.mem.eql(u8, directive, "tier")) {
                try tiers.append(.{ .opponent = try self.take_atom(), .tier = try self.take_u32() });
            } else if (std.mem.eql(u8, directive, "fatigue")) {
                count_relation = try self.take_atom();
                calm_label = try self.take_atom();
                _ = try self.expect(.colon);
                _ = try self.expect(.indent);
                while (self.current.tag != .dedent and self.current.tag != .eof) {
                    try self.take_word("stage");
                    try stages.append(.{ .relation = try self.take_atom(), .at = try self.take_u32(), .ttl = try self.take_u64(), .label = try self.take_atom() });
                }
                _ = try self.expect(.dedent);
            } else return self.set_error("unknown duel directive '{s}'", .{directive});
        }
        _ = try self.expect(.dedent);
        if (pairs.items.len == 0 or stages.items.len == 0) return self.set_error("duel '{s}' needs at least one pair and fatigue stage", .{name});
        return .{ .name = name, .pairs = try pairs.toOwnedSlice(), .fallbacks = try fallbacks.toOwnedSlice(), .win_at = win_at, .relations = relations, .tiers = try tiers.toOwnedSlice(), .fatigue_count_relation = count_relation, .fatigue_calm_label = calm_label, .fatigue_stages = try stages.toOwnedSlice(), .deal = try deal.toOwnedSlice(), .stumped = try stumped.toOwnedSlice() };
    }

    /// P23-01 declaration grammar. The ordered stage list defines progression; each vessel
    /// explicitly names its initial stage so scripts remain authoritative over setup.
    /// `score <Name>: "<lead MML>"`, or a block of `lead`, `bass`, `chords`, and `drums` lines
    /// with MML strings and `scene <Scene>` lines (P28-03, D-062). Each part is parsed here, so
    /// an MML error reports its script line and column.
    fn parse_score_decl(self: *Parser) !mml.ScoreDecl {
        const start_line = self.current.line;
        try self.advance(); // score
        const name = (try self.expect(.identifier)).slice;
        _ = try self.expect(.colon);
        var decl = mml.ScoreDecl{ .name = name, .line = start_line, .end_line = start_line };
        if (self.current.tag == .string_literal) {
            const tok = self.current;
            try self.advance();
            decl.parts[0] = tok.slice;
            decl.end_line = tok.line;
            try self.score_part_checks.append(self.allocator, .{ .name = name, .index = 0, .tok = tok });
            return decl;
        }
        _ = try self.expect(.indent);
        var end_line = start_line;
        var scenes = std.array_list.Managed([]const u8).init(self.allocator);
        var jumps = std.array_list.Managed(mml.JumpDecl).init(self.allocator);
        var fades = std.array_list.Managed(mml.FadeLineDecl).init(self.allocator);
        var seen = @as([mml.PART_COUNT]bool, @splat(false));
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "jump")) {
                // `jump <From> to <To> while [!]<Fact>` (P63-03, D-302).
                const at = self.current;
                end_line = @max(end_line, at.line);
                try self.advance();
                const from = (try self.expect(.identifier)).slice;
                _ = try self.expect(.kw_to);
                var to = (try self.expect(.identifier)).slice;
                // `to <Score> <Mark>` lands in another score (P63-05, D-304).
                var into: ?[]const u8 = null;
                if (self.current.tag == .identifier and !std.mem.eql(u8, self.current.slice, "while")) {
                    into = to;
                    to = (try self.expect(.identifier)).slice;
                }
                try self.take_word("while");
                const guard = try self.parse_music_guard(name, "jump", at);
                if (jumps.items.len == mml.MAX_JUMPS) return self.error_at(at, "score '{s}' has more than {d} jumps", .{ name, mml.MAX_JUMPS });
                try jumps.append(.{ .from = from, .to = to, .score = into, .negated = guard.negated, .relation = guard.pattern.relation, .args = guard.pattern.args, .line = at.line, .column = at.col });
                continue;
            }
            if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "fade")) {
                // `fade <what> to <N> [over <beats>] while [!]<Fact>` (P63-06, D-305).
                const at = self.current;
                end_line = @max(end_line, at.line);
                try self.advance();
                const f = try self.parse_music_fade(at);
                try self.take_word("while");
                const guard = try self.parse_music_guard(name, "fade", at);
                if (fades.items.len == mml.MAX_FADE_LINES) return self.error_at(at, "score '{s}' has more than {d} fade lines", .{ name, mml.MAX_FADE_LINES });
                try fades.append(.{ .param = f.param, .target = f.target, .beats = f.beats, .negated = guard.negated, .relation = guard.pattern.relation, .args = guard.pattern.args, .line = at.line, .column = at.col });
                continue;
            }
            if (std.mem.eql(u8, self.current.slice, "leave")) {
                // `leave at mark` (P63-05, D-304).
                const at = self.current;
                end_line = @max(end_line, at.line);
                try self.advance();
                try self.take_word("at");
                try self.take_word("mark");
                if (decl.leave_at_mark != null) return self.error_at(at, "score '{s}' says leave at mark twice", .{name});
                decl.leave_at_mark = .{ .line = at.line, .column = at.col };
                continue;
            }
            if (self.current.tag == .kw_scene) {
                end_line = @max(end_line, self.current.line);
                try self.advance();
                const scene = try self.parse_name();
                for (scenes.items) |prior| {
                    if (std.mem.eql(u8, prior, scene)) return self.set_error("score '{s}' names scene '{s}' twice", .{ name, scene });
                }
                if (scenes.items.len == mml.MAX_SCORE_SCENES) return self.set_error("score '{s}' names more than {d} scenes", .{ name, mml.MAX_SCORE_SCENES });
                try scenes.append(scene);
                continue;
            }
            const directive = self.current.slice;
            const index = for (mml.PART_NAMES, 0..) |part, i| {
                if (self.current.tag == .identifier and std.mem.eql(u8, part, directive)) break i;
            } else return self.set_error("unknown score directive '{s}'; use lead, bass, chords, drums, scene, jump, fade, or leave at mark", .{directive});
            if (seen[index]) return self.set_error("score '{s}' declares {s} twice", .{ name, directive });
            seen[index] = true;
            try self.advance();
            if (self.current.tag != .string_literal) return self.set_error("score '{s}' {s} needs an MML string", .{ name, directive });
            const tok = self.current;
            end_line = @max(end_line, tok.line);
            try self.advance();
            decl.parts[index] = tok.slice;
            try self.score_part_checks.append(self.allocator, .{ .name = name, .index = index, .tok = tok });
            // `while [!]<Fact> [fade <beats>]`: a layer (P63-04, D-303).
            if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "while") and self.current.line == tok.line) {
                const at = self.current;
                try self.advance();
                const guard = try self.parse_music_guard(name, "layer", at);
                var fade: u8 = mml.DEFAULT_LAYER_FADE;
                if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "fade")) {
                    try self.advance();
                    const beats = try self.take_u32();
                    if (beats > mml.MAX_LAYER_FADE) return self.error_at(at, "score '{s}' {s} fades over at most {d} beats", .{ name, directive, mml.MAX_LAYER_FADE });
                    fade = @intCast(beats);
                }
                decl.layers[index] = .{ .negated = guard.negated, .relation = guard.pattern.relation, .args = guard.pattern.args, .fade = fade, .line = at.line, .column = at.col };
            }
        }
        _ = try self.expect(.dedent);
        decl.scenes = try scenes.toOwnedSlice();
        decl.jumps = try jumps.toOwnedSlice();
        decl.fades = try fades.toOwnedSlice();
        decl.end_line = end_line;
        return decl;
    }

    /// `<what> to <N> [over <beats>]` after `fade` or `fade music` (P63-06, D-305): a part's
    /// volume or the tempo in percent, or the transposition in semitones, over 0 to 64 beats.
    fn parse_music_fade(self: *Parser, at: Token) !MusicFade {
        const word = self.current.slice;
        const param = (if (self.current.tag == .identifier) mml.FadeParam.from_word(word) else null) orelse
            return self.error_at(at, "fade moves lead, bass, chords, drums, tempo, or transpose, not '{s}'", .{word});
        try self.advance();
        _ = try self.expect(.kw_to);
        const target = try self.take_i32();
        const r = param.range();
        if (target < r.min or target > r.max) return self.error_at(at, "fade {s} goes to {d} to {d} {s}", .{ word, r.min, r.max, param.unit() });
        var beats: u8 = mml.DEFAULT_LAYER_FADE;
        if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "over")) {
            try self.advance();
            const n = try self.take_u32();
            if (n > mml.MAX_LAYER_FADE) return self.error_at(at, "fade {s} takes at most {d} beats", .{ word, mml.MAX_LAYER_FADE });
            beats = @intCast(n);
        }
        return .{ .param = param, .target = target, .beats = beats };
    }

    /// `[!]<Fact>` after a jump's or a layer's `while` (D-302, D-303): one fact of one or two
    /// named things or a number, never a variable.
    fn parse_music_guard(self: *Parser, name: []const u8, what: []const u8, at: Token) !struct { negated: bool, pattern: FactPattern } {
        const negated = self.current.tag == .kw_not;
        if (negated) try self.advance();
        const pattern = try self.parse_fact_pattern();
        if (pattern.args.len == 0 or pattern.args.len > 2) return self.error_at(at, "score '{s}' {s} guards with a fact of one or two things", .{ name, what });
        for (pattern.args) |arg| {
            const ok = arg.len > 0 and ((arg[0] >= 'A' and arg[0] <= 'Z') or (arg[0] >= '0' and arg[0] <= '9'));
            if (!ok) return self.error_at(at, "score '{s}' {s} guards with a fact of named things, not '{s}'", .{ name, what, arg });
        }
        return .{ .negated = negated, .pattern = pattern };
    }

    /// Parses one part's MML and maps an error inside the string to the script position: the
    /// token's column is its opening quote, so MML column 1 is one column to its right.
    fn check_score_part(self: *Parser, name: []const u8, index: usize, tok: Token, resolver: mml.InstrumentResolver) !void {
        var diag = mml.Diagnostic{};
        var score = mml.parse_with(self.allocator, tok.slice, mml.part_kind(index), resolver, &diag) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidScore => {
                const msg = std.fmt.bufPrint(&self.diag_buf, "score '{s}' {s}: {s}", .{ name, mml.PART_NAMES[index], diag.message }) catch "invalid MML";
                self.diagnostic = .{
                    .line = tok.opening_line() + diag.line - 1,
                    .column = if (diag.line == 1) tok.col + diag.column else diag.column,
                    .message = msg,
                };
                return error.UnexpectedToken;
            },
        };
        score.deinit();
    }

    fn check_score_marks(self: *Parser, decl: mml.ScoreDecl, all: []const mml.ScoreDecl) !void {
        var diag = mml.Diagnostic{};
        var part: usize = 0;
        var clock = decl.build_clock(self.allocator, &diag, &part) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidScore => {
                const msg = std.fmt.bufPrint(&self.diag_buf, "score '{s}' {s}: {s}", .{ decl.name, mml.PART_NAMES[part], diag.message }) catch "invalid MML";
                for (self.score_part_checks.items) |check| {
                    if (check.index != part or !std.mem.eql(u8, check.name, decl.name)) continue;
                    self.diagnostic = .{
                        .line = check.tok.opening_line() + diag.line - 1,
                        .column = if (diag.line == 1) check.tok.col + diag.column else diag.column,
                        .message = msg,
                    };
                    return error.UnexpectedToken;
                }
                self.diagnostic = .{ .line = decl.line, .column = 1, .message = msg };
                return error.UnexpectedToken;
            },
        };
        defer clock.deinit(self.allocator);
        // A layer comes in and goes out at a mark, so its score needs one (P63-04, D-303).
        if (!clock.has_marks()) for (decl.layers) |maybe| if (maybe) |layer| {
            const msg = std.fmt.bufPrint(&self.diag_buf, "score '{s}' has a layer but no mark for it to change at", .{decl.name}) catch "a layer needs a mark";
            self.diagnostic = .{ .line = layer.line, .column = layer.column, .message = msg };
            return error.UnexpectedToken;
        };
        // A fade line starts at a mark, so its score needs one (P63-06, D-305).
        if (!clock.has_marks() and decl.fades.len > 0) {
            const f = decl.fades[0];
            const msg = std.fmt.bufPrint(&self.diag_buf, "score '{s}' has a fade line but no mark for it to start at", .{decl.name}) catch "a fade line needs a mark";
            self.diagnostic = .{ .line = f.line, .column = f.column, .message = msg };
            return error.UnexpectedToken;
        }
        // Leaving at a mark needs one to leave at (P63-05, D-304).
        if (decl.leave_at_mark) |at| if (!clock.has_marks()) {
            const msg = std.fmt.bufPrint(&self.diag_buf, "score '{s}' leaves at a mark but has none", .{decl.name}) catch "leave at mark needs a mark";
            self.diagnostic = .{ .line = at.line, .column = at.column, .message = msg };
            return error.UnexpectedToken;
        };
        // A jump leaves from a mark of this score and lands on one of it (P63-03, D-302) or of
        // the score it names (P63-05, D-304).
        for (decl.jumps) |j| {
            if (clock.mark_index(j.from) == null) return self.jump_mark_error(decl.name, j, j.from);
            const into = j.score orelse {
                if (clock.mark_index(j.to) == null) return self.jump_mark_error(decl.name, j, j.to);
                continue;
            };
            const other = for (all) |o| {
                if (std.mem.eql(u8, o.name, into)) break o;
            } else {
                const msg = std.fmt.bufPrint(&self.diag_buf, "score '{s}' jumps into undeclared score '{s}'", .{ decl.name, into }) catch "jump into an undeclared score";
                self.diagnostic = .{ .line = j.line, .column = j.column, .message = msg };
                return error.UnexpectedToken;
            };
            var other_diag = mml.Diagnostic{};
            var other_clock = other.build_clock(self.allocator, &other_diag, &part) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                // Its own check reports it.
                error.InvalidScore => continue,
            };
            defer other_clock.deinit(self.allocator);
            if (other_clock.mark_index(j.to) == null) {
                const msg = std.fmt.bufPrint(&self.diag_buf, "score '{s}' jumps to '{s}', which is not a mark of score '{s}'", .{ decl.name, j.to, into }) catch "jump names an unknown mark";
                self.diagnostic = .{ .line = j.line, .column = j.column, .message = msg };
                return error.UnexpectedToken;
            }
        }
    }

    fn jump_mark_error(self: *Parser, name: []const u8, j: mml.JumpDecl, mark: []const u8) error{UnexpectedToken} {
        const msg = std.fmt.bufPrint(&self.diag_buf, "score '{s}' jumps by '{s}', which is not one of its marks", .{ name, mark }) catch "jump names an unknown mark";
        self.diagnostic = .{ .line = j.line, .column = j.column, .message = msg };
        return error.UnexpectedToken;
    }

    /// `play score <Name>` or `stop score` (P28-03, D-062).
    fn parse_music_stmt(self: *Parser) !Stmt {
        const is_play = self.current.tag == .kw_play;
        try self.advance();
        _ = try self.expect(.kw_score);
        if (!is_play) return .{ .play_score = null };
        const tok = try self.expect(.identifier);
        try self.score_refs.append(.{ .score = tok.slice, .line = tok.opening_line(), .column = tok.col });
        return .{ .play_score = tok.slice };
    }

    fn parse_degradation_decl(self: *Parser) !DegradationDecl {
        try self.advance(); // degradation
        const name = try self.take_atom();
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);
        var substance: ?[]const u8 = null;
        var stages = std.array_list.Managed(DegradationStageDecl).init(self.allocator);
        var vessels = std.array_list.Managed(DegradationVesselDecl).init(self.allocator);
        var spill_per_moving_tick: u32 = 0;
        var relations = (DegradationDecl{ .name = "", .substance = "", .stages = &.{}, .vessels = &.{} }).relations;

        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const directive = self.current.slice;
            try self.advance();
            if (std.mem.eql(u8, directive, "substance")) {
                if (substance != null) return self.set_error("degradation '{s}' declares substance twice", .{name});
                substance = try self.take_atom();
            } else if (std.mem.eql(u8, directive, "stage")) {
                const stage_name = try self.take_atom();
                // `stage Name lasts N ticks`, or `lasts forever` for the last stage (D-345).
                const duration: u64 = if (std.mem.eql(u8, self.current.slice, "lasts")) blk: {
                    try self.advance();
                    if (std.mem.eql(u8, self.current.slice, "forever")) {
                        try self.advance();
                        break :blk 0;
                    }
                    const n = try self.take_ticks();
                    if (n == 0) return self.set_error("stage '{s}' lasts 0 ticks; write 'lasts forever' for the last stage", .{stage_name});
                    break :blk n;
                } else try self.take_u64();
                try stages.append(.{ .name = stage_name, .duration_ticks = duration });
            } else if (std.mem.eql(u8, directive, "vessel") and self.peek_word_after_atom("holds")) {
                // `vessel Name holds N, filled N, starts Stage` (D-345).
                const line = self.current.line;
                const vessel_name = try self.take_atom();
                try self.take_word("holds");
                const capacity = try self.take_u32();
                try self.take_comma_on(line);
                try self.take_word("filled");
                const volume = try self.take_u32();
                try self.take_comma_on(line);
                try self.take_word("starts");
                try vessels.append(.{ .name = vessel_name, .capacity = capacity, .initial_volume = volume, .initial_stage = try self.take_atom() });
            } else if (std.mem.eql(u8, directive, "vessel")) {
                try vessels.append(.{
                    .name = try self.take_atom(),
                    .capacity = try self.take_u32(),
                    .initial_volume = try self.take_u32(),
                    .initial_stage = try self.take_atom(),
                });
            } else if (std.mem.eql(u8, directive, "spill")) {
                spill_per_moving_tick = try self.take_u32();
            } else if (std.mem.eql(u8, directive, "relations")) {
                for (&relations) |*relation| relation.* = try self.take_atom();
            } else return self.set_error("unknown degradation directive '{s}'", .{directive});
        }
        _ = try self.expect(.dedent);
        if (substance == null or stages.items.len < 2 or vessels.items.len == 0)
            return self.set_error("degradation '{s}' needs a substance, at least two stages, and a vessel", .{name});
        return .{
            .name = name,
            .substance = substance.?,
            .stages = try stages.toOwnedSlice(),
            .vessels = try vessels.toOwnedSlice(),
            .spill_per_moving_tick = spill_per_moving_tick,
            .relations = relations,
        };
    }

    /// P25-01 grammar. `size` and `cell` are required; attribute lines name a cell or, with a
    /// trailing width and height, a rectangle. Bounds are checked here so a script error points
    /// at the grid rather than surfacing later as an engine validation failure.
    fn parse_grid_decl(self: *Parser) !GridDecl {
        const grid_line: u32 = @intCast(self.current.line);
        var end_line = grid_line;
        try self.advance(); // grid
        const name = (try self.expect(.identifier)).slice;
        _ = try self.expect(.kw_in);
        // A string literal names a multi-word scene (`grid Racks in "Wine Cellar":`).
        const room = try self.take_atom();
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);
        var width: ?u32 = null;
        var height: u32 = 0;
        var cell_size: ?u32 = null;
        var origin_x: i32 = 0;
        var origin_y: i32 = 0;
        var rects = std.array_list.Managed(GridRectDecl).init(self.allocator);
        var places = std.array_list.Managed(GridPlaceDecl).init(self.allocator);
        var rates = @as([4]?u32, @splat(null));
        const rate_names = [_][]const u8{ "burn", "spread", "dissipate", "flow" };

        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const directive = self.current.slice;
            const directive_line: u32 = @intCast(self.current.line);
            end_line = @max(end_line, directive_line);
            try self.advance();
            if (std.mem.eql(u8, directive, "size")) {
                if (width != null) return self.set_error("grid '{s}' declares size twice", .{name});
                width = try self.take_u32();
                height = try self.take_u32();
            } else if (std.mem.eql(u8, directive, "cell")) {
                if (cell_size != null) return self.set_error("grid '{s}' declares cell twice", .{name});
                cell_size = try self.take_u32();
            } else if (std.mem.eql(u8, directive, "origin")) {
                origin_x = try self.take_i32();
                origin_y = try self.take_i32();
            } else if (rate_index(&rate_names, directive)) |r| {
                if (rates[r] != null) return self.set_error("grid '{s}' declares {s} twice", .{ name, directive });
                rates[r] = try self.take_u32();
            } else if (std.mem.eql(u8, directive, "place")) {
                var place: GridPlaceDecl = .{ .mark = try self.take_atom(), .x = try self.take_u32(), .y = try self.take_u32(), .line = directive_line };
                // `up <N>` lifts the mark above its cell centre (D-229).
                if (self.current.tag == .identifier and self.current.line == directive_line and std.mem.eql(u8, self.current.slice, "up")) {
                    try self.advance();
                    place.up = try self.take_u32();
                }
                try places.append(place);
            } else if (grid_mod.Attribute.from_name(directive) != null) {
                var rect = GridRectDecl{ .attribute = directive, .x = try self.take_u32(), .y = try self.take_u32() };
                if (self.current.tag == .number) {
                    rect.width = try self.take_u32();
                    rect.height = try self.take_u32();
                }
                try rects.append(rect);
            } else return self.set_error("unknown grid directive '{s}'", .{directive});
        }
        _ = try self.expect(.dedent);

        const w = width orelse return self.set_error("grid '{s}' needs a size", .{name});
        const size = cell_size orelse return self.set_error("grid '{s}' needs a cell size", .{name});
        if (w == 0 or height == 0 or size == 0 or w > std.math.maxInt(u16) or height > std.math.maxInt(u16) or
            @as(u64, w) * height > grid_mod.MAX_CELLS)
            return self.set_error("grid '{s}' size must be positive with at most {d} cells", .{ name, grid_mod.MAX_CELLS });
        for (rects.items) |rect| {
            if (rect.width == 0 or rect.height == 0 or @as(u64, rect.x) + rect.width > w or @as(u64, rect.y) + rect.height > height)
                return self.set_error("grid '{s}' {s} cells lie outside the grid", .{ name, rect.attribute });
        }
        for (places.items) |place| {
            if (place.x >= w or place.y >= height) return self.set_error("grid '{s}' places '{s}' outside the grid", .{ name, place.mark });
        }
        return .{
            .name = name,
            .room = room,
            .width = w,
            .height = height,
            .cell_size = size,
            .origin_x = origin_x,
            .origin_y = origin_y,
            .rects = try rects.toOwnedSlice(),
            .places = try places.toOwnedSlice(),
            .burn_ticks = rates[0] orelse 0,
            .spread_ticks = rates[1] orelse 0,
            .dissipate_ticks = rates[2] orelse 0,
            .flow_ticks = rates[3] orelse 0,
            .line = grid_line,
            .end_line = end_line,
        };
    }

    /// P33-01 grammar. `actor`, `target`, and at least one trigger line are required.
    fn parse_agenda_decl(self: *Parser) !AgendaDecl {
        try self.advance(); // agenda
        const name = (try self.expect(.identifier)).slice;
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);
        var actor: ?[]const u8 = null;
        var target: ?[]const u8 = null;
        var decl = AgendaDecl{ .name = name, .actor = "", .target = "", .clauses = &.{} };
        var clauses = std.array_list.Managed(AgendaClauseDecl).init(self.allocator);
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const directive = self.current.slice;
            try self.advance();
            if (std.mem.eql(u8, directive, "actor")) {
                if (actor != null) return self.set_error("agenda '{s}' declares actor twice", .{name});
                actor = (try self.expect(.identifier)).slice;
            } else if (std.mem.eql(u8, directive, "target")) {
                if (target != null) return self.set_error("agenda '{s}' declares target twice", .{name});
                target = (try self.expect(.identifier)).slice;
            } else if (std.mem.eql(u8, directive, "priority")) {
                const value = try self.take_u32();
                if (value > std.math.maxInt(u16)) return self.set_error("agenda '{s}' priority is above {d}", .{ name, std.math.maxInt(u16) });
                decl.priority = @intCast(value);
            } else if (std.mem.eql(u8, directive, "cooldown")) {
                decl.cooldown_ticks = try self.take_u32();
            } else if (std.mem.eql(u8, directive, "once")) {
                decl.once = true;
            } else if (std.mem.eql(u8, directive, "requires") or std.mem.eql(u8, directive, "unless")) {
                const pattern = try self.parse_fact_pattern();
                if (pattern.args.len == 0 or pattern.args.len > 2)
                    return self.set_error("agenda '{s}' trigger {s} needs one or two arguments", .{ name, pattern.relation });
                try clauses.append(.{ .pattern = pattern, .negated = directive[0] == 'u' });
            } else return self.set_error("unknown agenda directive '{s}'", .{directive});
        }
        _ = try self.expect(.dedent);
        decl.actor = actor orelse return self.set_error("agenda '{s}' needs an actor", .{name});
        decl.target = target orelse return self.set_error("agenda '{s}' needs a target", .{name});
        if (std.mem.eql(u8, decl.actor, decl.target)) return self.set_error("agenda '{s}' cannot target its own actor", .{name});
        if (clauses.items.len == 0 or clauses.items.len > agency_mod.MAX_CLAUSES)
            return self.set_error("agenda '{s}' needs between 1 and {d} trigger lines", .{ name, agency_mod.MAX_CLAUSES });
        decl.clauses = try clauses.toOwnedSlice();
        return decl;
    }

    fn parse_goal_decl(self: *Parser) !GoalDecl {
        try self.advance(); // goal
        const name = (try self.expect(.identifier)).slice;
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);
        var needs = std.array_list.Managed(GoalNeedDecl).init(self.allocator);
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const directive = self.current.slice;
            if (self.current.tag != .identifier or !std.mem.eql(u8, directive, "need"))
                return self.set_error("goal '{s}' expects a 'need <Name>:' block, found '{s}'", .{ name, directive });
            try self.advance();
            try self.count_item(.needs, needs.items.len + 1, self.current);
            const need_name = (try self.expect(.identifier)).slice;
            for (needs.items) |prior| {
                if (std.mem.eql(u8, prior.name, need_name))
                    return self.set_error("goal '{s}' declares need '{s}' twice", .{ name, need_name });
            }
            var after = std.array_list.Managed([]const u8).init(self.allocator);
            if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "after")) {
                try self.advance();
                while (true) {
                    try after.append((try self.expect(.identifier)).slice);
                    if (self.current.tag != .comma) break;
                    try self.advance();
                }
                if (after.items.len > hint_mod.MAX_AFTER)
                    return self.set_error("need '{s}' waits on more than {d} prerequisites", .{ need_name, hint_mod.MAX_AFTER });
            }
            _ = try self.expect(.colon);
            _ = try self.expect(.indent);
            var pattern: ?FactPattern = null;
            var room: ?[]const u8 = null;
            var hints = std.array_list.Managed(GoalHintDecl).init(self.allocator);
            while (self.current.tag != .dedent and self.current.tag != .eof) {
                const need_directive = self.current.slice;
                if (self.current.tag != .identifier)
                    return self.set_error("need '{s}' expects 'met', 'room', or 'hint', found '{s}'", .{ need_name, need_directive });
                try self.advance();
                if (std.mem.eql(u8, need_directive, "met")) {
                    if (pattern != null) return self.set_error("need '{s}' declares met twice", .{need_name});
                    const fact = try self.parse_fact_pattern();
                    if (fact.args.len == 0 or fact.args.len > 2)
                        return self.set_error("need '{s}' met pattern needs one or two arguments", .{need_name});
                    pattern = fact;
                } else if (std.mem.eql(u8, need_directive, "room")) {
                    if (room != null) return self.set_error("need '{s}' declares room twice", .{need_name});
                    room = (try self.expect(.identifier)).slice;
                } else if (std.mem.eql(u8, need_directive, "hint")) {
                    const tier_tok = self.current;
                    const tier = try self.take_u32();
                    if (hint_mod.Tier.fromInt(tier) == null)
                        return self.error_at(tier_tok, "need '{s}' hint tier is {d}; tiers count from 1 (room), 2 (thing), and 3 (relation), and a script may write more up to {d}", .{ need_name, tier, hint_mod.MAX_TIERS });
                    try self.count_item(.hints, tier, tier_tok);
                    for (hints.items) |prior| {
                        if (prior.tier == tier) return self.set_error("need '{s}' already has a tier {d} hint", .{ need_name, tier });
                    }
                    const text = (try self.expect(.string_literal)).slice;
                    if (text.len == 0 or text.len > hint_mod.MAX_HINT_TEXT)
                        return self.set_error("need '{s}' hint text must be 1 to {d} bytes", .{ need_name, hint_mod.MAX_HINT_TEXT });
                    try hints.append(.{ .tier = tier, .text = text });
                } else return self.set_error("unknown need directive '{s}'", .{need_directive});
            }
            _ = try self.expect(.dedent);
            const met = pattern orelse return self.set_error("need '{s}' needs a 'met <Fact>' line", .{need_name});
            try needs.append(.{
                .name = need_name,
                .pattern = met,
                .after = try after.toOwnedSlice(),
                .room = room,
                .hints = try hints.toOwnedSlice(),
            });
        }
        _ = try self.expect(.dedent);
        if (needs.items.len == 0) return self.set_error("goal '{s}' needs at least one need", .{name});
        if (needs.items.len > hint_mod.MAX_NEEDS)
            return self.set_error("goal '{s}' has more than {d} needs", .{ name, hint_mod.MAX_NEEDS });
        return .{ .name = name, .needs = try needs.toOwnedSlice() };
    }

    /// Parses `spellbook <Name>:`: word lines in three kinds and the rows that combine them.
    /// A word is checked against its kind and a row against the declared words here, so a
    /// misspelled or misplaced word names the line that got it wrong (P44-04).
    fn parse_spellbook_decl(self: *Parser) !SpellbookDecl {
        try self.advance(); // spellbook
        const name = (try self.expect(.identifier)).slice;
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);
        var words = std.array_list.Managed(SpellWordDecl).init(self.allocator);
        var spells = std.array_list.Managed(SpellPatternDecl).init(self.allocator);
        var kind_counts = [3]usize{ 0, 0, 0 };
        var at: ?[]const u8 = null;
        var at_token: Token = undefined;
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const directive = self.current.slice;
            const directive_token = self.current;
            if (self.current.tag != .identifier)
                return self.set_error("spellbook '{s}' expects 'power', 'element', 'form', 'spell', or 'at', found '{s}'", .{ name, directive });
            try self.advance();
            if (std.mem.eql(u8, directive, "at")) {
                if (at != null) return self.error_at(directive_token, "spellbook '{s}' has two 'at' lines; its menu opens at one prop", .{name});
                if (self.current.line != directive_token.line) return self.error_at(directive_token, "'at' names the prop whose menu combines the words, such as 'at Altar'", .{});
                at = try self.take_room_name("");
                at_token = directive_token;
            } else if (std.mem.eql(u8, directive, "power") or std.mem.eql(u8, directive, "element") or std.mem.eql(u8, directive, "form")) {
                const kind: spell_mod.Kind = if (std.mem.eql(u8, directive, "power"))
                    .power
                else if (std.mem.eql(u8, directive, "element"))
                    .element
                else
                    .form;
                const kind_slot = kind.index();
                var line_count: usize = 0;
                while (self.current.tag != .dedent and self.current.tag != .eof) {
                    try self.count_item(.words, kind_counts[kind_slot] + 1, self.current);
                    const word_name = (try self.expect(.identifier)).slice;
                    if (word_name.len > spell_mod.MAX_WORD_TEXT)
                        return self.set_error("spellbook '{s}' word '{s}' is longer than {d} bytes", .{ name, word_name, spell_mod.MAX_WORD_TEXT });
                    for (words.items) |prior| {
                        if (std.mem.eql(u8, prior.name, word_name))
                            return self.set_error("spellbook '{s}' declares word '{s}' twice", .{ name, word_name });
                    }
                    for (spells.items) |prior| {
                        if (std.mem.eql(u8, prior.name, word_name))
                            return self.set_error("spellbook '{s}' word '{s}' reuses a spell name", .{ name, word_name });
                    }
                    line_count += 1;
                    kind_counts[kind_slot] += 1;
                    if (kind_counts[kind_slot] > spell_mod.MAX_WORDS_PER_KIND)
                        return self.set_error("spellbook '{s}' declares more than {d} {s} words", .{ name, spell_mod.MAX_WORDS_PER_KIND, directive });
                    try words.append(.{ .kind = kind, .name = word_name });
                    if (self.current.tag != .comma) break;
                    try self.advance();
                }
                if (line_count == 0) return self.set_error("spellbook '{s}' declares no {s} words", .{ name, directive });
            } else if (std.mem.eql(u8, directive, "spell")) {
                try self.count_item(.spells, spells.items.len + 1, self.current);
                const spell_name = (try self.expect(.identifier)).slice;
                _ = try self.expect(.colon);
                const power = (try self.expect(.identifier)).slice;
                if (self.current.tag == .comma) try self.advance();
                const element = (try self.expect(.identifier)).slice;
                if (self.current.tag == .comma) try self.advance();
                const form = (try self.expect(.identifier)).slice;
                if (self.current.tag == .comma)
                    return self.set_error("spell '{s}' takes exactly three words: a power, an element, and a form", .{spell_name});
                for (spells.items) |prior| {
                    if (std.mem.eql(u8, prior.name, spell_name))
                        return self.set_error("spellbook '{s}' declares spell '{s}' twice", .{ name, spell_name });
                }
                for (words.items) |prior| {
                    if (std.mem.eql(u8, prior.name, spell_name))
                        return self.set_error("spell '{s}' reuses the word '{s}'", .{ spell_name, spell_name });
                }
                try spells.append(.{ .name = spell_name, .power = power, .element = element, .form = form });
            } else return self.set_error("unknown spellbook directive '{s}'; expected 'power', 'element', 'form', 'spell', or 'at'", .{directive});
        }
        _ = try self.expect(.dedent);
        if (words.items.len == 0) return self.set_error("spellbook '{s}' declares no words", .{name});
        if (spells.items.len == 0) return self.set_error("spellbook '{s}' declares no spells", .{name});
        if (spells.items.len > spell_mod.MAX_SPELLS)
            return self.set_error("spellbook '{s}' declares more than {d} spells", .{ name, spell_mod.MAX_SPELLS });
        for (spells.items, 0..) |source, si| {
            const rows = [_]struct { kind: spell_mod.Kind, word: []const u8 }{
                .{ .kind = .power, .word = source.power },
                .{ .kind = .element, .word = source.element },
                .{ .kind = .form, .word = source.form },
            };
            for (rows) |row| {
                const found = spell_word_kind(words.items, row.word) orelse
                    return self.set_error("spell '{s}' names '{s}', which is not a word of spellbook '{s}'", .{ source.name, row.word, name });
                if (found != row.kind)
                    return self.set_error("spell '{s}' puts '{s}' in the {s} slot, but '{s}' is a word of another kind", .{ source.name, row.word, row.kind.label(), row.word });
            }
            for (spells.items[0..si]) |prior| {
                if (std.mem.eql(u8, prior.power, source.power) and std.mem.eql(u8, prior.element, source.element) and std.mem.eql(u8, prior.form, source.form))
                    return self.set_error("spell '{s}' uses the same three words as spell '{s}'", .{ source.name, prior.name });
            }
        }
        return .{ .name = name, .words = try words.toOwnedSlice(), .spells = try spells.toOwnedSlice(), .at = at, .at_token = at_token };
    }

    /// A spellbook's `at` prop must be one a scene lists (D-231), since its menu opens on a
    /// click or a typed `use` of that prop.
    fn check_spellbook_props(self: *Parser, ast: *AST) !void {
        for (ast.spellbooks.items) |book| {
            const prop = book.at orelse continue;
            if (contains(ast.props.items, prop)) continue;
            var hints = Suggestions{};
            for (ast.props.items) |name| hints.consider(prop, name);
            self.suggestion = hints.result();
            return self.error_at(book.at_token, "spellbook '{s}' opens at '{s}', which no scene declares in 'props:'", .{ book.name, prop });
        }
    }

    fn spell_word_kind(words: []const SpellWordDecl, name: []const u8) ?spell_mod.Kind {
        for (words) |word| if (std.mem.eql(u8, word.name, name)) return word.kind;
        return null;
    }

    /// Parses `decision <Name>:`: an actor, a cue, trigger lines, and scored options (P44-05).
    /// A malformed line names the decision or option that owns it, so a misplaced score reports
    /// where it went wrong rather than at the end of the block.
    fn parse_decision_decl(self: *Parser) !DecisionDecl {
        try self.advance(); // decision
        const name = (try self.expect(.identifier)).slice;
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);
        var actor: ?[]const u8 = null;
        var cue: ?[]const u8 = null;
        var clauses = std.array_list.Managed(DecisionClauseDecl).init(self.allocator);
        var options = std.array_list.Managed(DecisionOptionDecl).init(self.allocator);
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            // Directives are matched by text, as agendas are: `unless` is a keyword token.
            const directive = self.current.slice;
            try self.advance();
            if (std.mem.eql(u8, directive, "actor")) {
                if (actor != null) return self.set_error("decision '{s}' declares actor twice", .{name});
                actor = (try self.expect(.identifier)).slice;
            } else if (std.mem.eql(u8, directive, "fires")) {
                if (cue != null) return self.set_error("decision '{s}' declares fires twice", .{name});
                cue = (try self.expect(.identifier)).slice;
            } else if (std.mem.eql(u8, directive, "requires") or std.mem.eql(u8, directive, "unless")) {
                try clauses.append(.{
                    .pattern = try self.decision_clause("decision", name),
                    .negated = std.mem.eql(u8, directive, "unless"),
                });
                if (clauses.items.len > decision_mod.MAX_CLAUSES)
                    return self.set_error("decision '{s}' has more than {d} trigger lines", .{ name, decision_mod.MAX_CLAUSES });
            } else if (std.mem.eql(u8, directive, "option")) {
                try self.count_item(.options, options.items.len + 1, self.current);
                const option_name = (try self.expect(.identifier)).slice;
                for (options.items) |prior| {
                    if (std.mem.eql(u8, prior.name, option_name))
                        return self.set_error("decision '{s}' declares option '{s}' twice", .{ name, option_name });
                }
                _ = try self.expect(.colon);
                _ = try self.expect(.indent);
                var picks = std.array_list.Managed(DecisionPickDecl).init(self.allocator);
                while (self.current.tag != .dedent and self.current.tag != .eof) {
                    const line = self.current.slice;
                    if (self.current.tag != .identifier or !(std.mem.eql(u8, line, "picks") or std.mem.eql(u8, line, "drops")))
                        return self.set_error("option '{s}' expects a 'picks' or 'drops' line, found '{s}'", .{ option_name, line });
                    try self.advance();
                    const points = try self.take_u32();
                    if (points == 0 or points > decision_mod.MAX_POINTS)
                        return self.set_error("option '{s}' scores {d}; use 1 to {d}", .{ option_name, points, decision_mod.MAX_POINTS });
                    // `when` and `unless` are keyword tokens, so match the text, not the tag.
                    const modifier = self.current.slice;
                    if (!(std.mem.eql(u8, modifier, "when") or std.mem.eql(u8, modifier, "unless")))
                        return self.set_error("option '{s}' needs 'when' or 'unless' after its points", .{option_name});
                    const negated = std.mem.eql(u8, modifier, "unless");
                    try self.advance();
                    const signed: i32 = if (std.mem.eql(u8, line, "drops")) -@as(i32, @intCast(points)) else @intCast(points);
                    try picks.append(.{
                        .points = signed,
                        .pattern = try self.decision_clause("option", option_name),
                        .negated = negated,
                    });
                    if (picks.items.len > decision_mod.MAX_PICKS)
                        return self.set_error("option '{s}' scores more than {d} lines", .{ option_name, decision_mod.MAX_PICKS });
                }
                _ = try self.expect(.dedent);
                if (picks.items.len == 0) return self.set_error("option '{s}' scores no lines", .{option_name});
                try options.append(.{ .name = option_name, .picks = try picks.toOwnedSlice() });
            } else return self.set_error("unknown decision directive '{s}'; expected 'actor', 'fires', 'requires', 'unless', or 'option'", .{directive});
        }
        _ = try self.expect(.dedent);
        if (clauses.items.len == 0)
            return self.set_error("decision '{s}' needs at least one 'requires' or 'unless' line", .{name});
        if (options.items.len == 0 or options.items.len > decision_mod.MAX_OPTIONS)
            return self.set_error("decision '{s}' needs between 1 and {d} options", .{ name, decision_mod.MAX_OPTIONS });
        return .{
            .name = name,
            .actor = actor orelse return self.set_error("decision '{s}' needs an actor", .{name}),
            .cue = cue orelse return self.set_error("decision '{s}' needs a cue, as 'fires <Name>'", .{name}),
            .clauses = try clauses.toOwnedSlice(),
            .options = try options.toOwnedSlice(),
        };
    }

    /// Parses `dilemma <Name>:` (P45-03). Tier lines name the axis they lean toward, so the
    /// block reads from the axis to the counter-axis; a missing tier is an error here, so no
    /// weighing can fall silent.
    fn parse_dilemma_decl(self: *Parser) !DilemmaDecl {
        try self.advance(); // dilemma
        const name_tok = try self.expect(.identifier);
        const name = name_tok.slice;
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);
        var actor: ?[]const u8 = null;
        var cue: ?[]const u8 = null;
        var axis: ?[]const u8 = null;
        var counter: ?[]const u8 = null;
        var clauses = std.array_list.Managed(DecisionClauseDecl).init(self.allocator);
        var leans = std.array_list.Managed(DilemmaLeanDecl).init(self.allocator);
        var drifts = std.array_list.Managed(DilemmaDriftDecl).init(self.allocator);
        var appeals = std.array_list.Managed(DilemmaAppealDecl).init(self.allocator);
        const TierLine = struct { strength: enum { strong, moderate, neutral }, toward: []const u8, response: DilemmaResponseDecl, at: Token };
        var tiers = std.array_list.Managed(TierLine).init(self.allocator);
        // Where each lean names its axis, so a wrong name is reported on its own line.
        var lean_at = std.array_list.Managed(Token).init(self.allocator);
        var tier_bounds: ?[2]u8 = null;
        var drift_cap: ?u8 = null;
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            // Directives are matched by text: `unless` and `when` are keyword tokens.
            const directive_tok = self.current;
            const directive = directive_tok.slice;
            try self.advance();
            if (std.mem.eql(u8, directive, "actor")) {
                if (actor != null) return self.dilemma_fail(self.current, name, &.{"declares actor twice"});
                actor = (try self.expect(.identifier)).slice;
            } else if (std.mem.eql(u8, directive, "fires")) {
                if (cue != null) return self.dilemma_fail(self.current, name, &.{"declares fires twice"});
                cue = (try self.expect(.identifier)).slice;
            } else if (std.mem.eql(u8, directive, "requires") or std.mem.eql(u8, directive, "unless")) {
                try clauses.append(.{
                    .pattern = try self.decision_clause("dilemma", name),
                    .negated = std.mem.eql(u8, directive, "unless"),
                });
                if (clauses.items.len > dilemma_mod.MAX_CLAUSES)
                    return self.dilemma_fail(self.current, name, &.{std.fmt.comptimePrint("has more than {d} trigger lines", .{dilemma_mod.MAX_CLAUSES})});
            } else if (std.mem.eql(u8, directive, "weighs")) {
                if (axis != null) return self.dilemma_fail(self.current, name, &.{"declares weighs twice"});
                axis = (try self.expect(.identifier)).slice;
                if (!std.mem.eql(u8, self.current.slice, "against"))
                    return self.dilemma_fail(self.current, name, &.{"expects 'weighs <Axis> against <Axis>'"});
                try self.advance();
                counter = (try self.expect(.identifier)).slice;
            } else if (std.mem.eql(u8, directive, "leans")) {
                const points = try self.take_u32();
                if (points == 0 or points > dilemma_mod.MAX_LEAN)
                    return self.dilemma_fail(self.current, name, &.{std.fmt.comptimePrint("leans more than {d} or less than 1; use 1 to {d}", .{ dilemma_mod.MAX_LEAN, dilemma_mod.MAX_LEAN })});
                if (!std.mem.eql(u8, self.current.slice, "toward"))
                    return self.dilemma_fail(self.current, name, &.{"expects 'leans <N> toward <Axis> when <Fact>'"});
                try self.advance();
                const toward_tok = try self.expect(.identifier);
                try lean_at.append(toward_tok);
                const toward = toward_tok.slice;
                const modifier = self.current.slice;
                if (!(std.mem.eql(u8, modifier, "when") or std.mem.eql(u8, modifier, "unless")))
                    return self.dilemma_fail(self.current, name, &.{ "needs 'when' or 'unless' after 'toward ", toward, "'" });
                try self.advance();
                try leans.append(.{
                    .points = points,
                    .toward = toward,
                    .pattern = try self.decision_clause("dilemma", name),
                    .negated = std.mem.eql(u8, modifier, "unless"),
                });
                if (leans.items.len > dilemma_mod.MAX_LEANS)
                    return self.dilemma_fail(self.current, name, &.{std.fmt.comptimePrint("has more than {d} lean lines", .{dilemma_mod.MAX_LEANS})});
            } else if (std.mem.eql(u8, directive, "appeals")) {
                const points = try self.take_u32();
                if (points == 0 or points > dilemma_mod.MAX_APPEAL)
                    return self.dilemma_fail(self.current, name, &.{std.fmt.comptimePrint("appeals more than {d} or less than 1; use 1 to {d}", .{ dilemma_mod.MAX_APPEAL, dilemma_mod.MAX_APPEAL })});
                if (!std.mem.eql(u8, self.current.slice, "to"))
                    return self.dilemma_fail(self.current, name, &.{"expects 'appeals <N> to <Axis>'"});
                try self.advance();
                const axis_tok = try self.expect(.identifier);
                for (appeals.items) |prior| {
                    if (std.mem.eql(u8, prior.axis, axis_tok.slice))
                        return self.dilemma_fail(axis_tok, name, &.{ "declares an appeal to '", axis_tok.slice, "' twice" });
                }
                var toward = axis_tok.slice;
                var toward_at = axis_tok;
                if (std.mem.eql(u8, self.current.slice, "toward") and self.current.line == axis_tok.line) {
                    try self.advance();
                    toward_at = try self.expect(.identifier);
                    toward = toward_at.slice;
                }
                try appeals.append(.{ .points = points, .axis = axis_tok.slice, .toward = toward, .at = toward_at });
                if (appeals.items.len > dilemma_mod.MAX_APPEALS)
                    return self.dilemma_fail(axis_tok, name, &.{std.fmt.comptimePrint("has more than {d} appeal lines", .{dilemma_mod.MAX_APPEALS})});
            } else if (std.mem.eql(u8, directive, "drifts")) {
                const points = try self.take_u32();
                if (points == 0 or points > dilemma_mod.MAX_DRIFT)
                    return self.dilemma_fail(self.current, name, &.{std.fmt.comptimePrint("drifts more than {d} or less than 1; use 1 to {d}", .{ dilemma_mod.MAX_DRIFT, dilemma_mod.MAX_DRIFT })});
                var away = false;
                if (std.mem.eql(u8, self.current.slice, "away")) {
                    try self.advance();
                    if (!std.mem.eql(u8, self.current.slice, "from"))
                        return self.dilemma_fail(self.current, name, &.{"expects 'drifts <N> toward <Axis>' or 'drifts <N> away from <Axis>'"});
                    away = true;
                } else if (!std.mem.eql(u8, self.current.slice, "toward"))
                    return self.dilemma_fail(self.current, name, &.{"expects 'drifts <N> toward <Axis>' or 'drifts <N> away from <Axis>'"});
                try self.advance();
                const drift_axis = (try self.expect(.identifier)).slice;
                const modifier = self.current.slice;
                if (!(std.mem.eql(u8, modifier, "when") or std.mem.eql(u8, modifier, "unless")))
                    return self.dilemma_fail(self.current, name, &.{ "needs 'when' or 'unless' after the axis '", drift_axis, "'" });
                try self.advance();
                try drifts.append(.{
                    .points = points,
                    .away = away,
                    .axis = drift_axis,
                    .pattern = try self.decision_clause("dilemma", name),
                    .negated = std.mem.eql(u8, modifier, "unless"),
                });
                if (drifts.items.len > dilemma_mod.MAX_DRIFTS)
                    return self.dilemma_fail(self.current, name, &.{std.fmt.comptimePrint("has more than {d} drift lines", .{dilemma_mod.MAX_DRIFTS})});
            } else if (std.mem.eql(u8, directive, "tiers")) {
                // `tiers 8 and 4`: the strong and moderate boundaries, mirrored (D-183).
                if (tier_bounds != null) return self.dilemma_fail(directive_tok, name, &.{"declares tiers twice"});
                const strong_tok = self.current;
                const strong = try self.take_u32();
                if (self.current.tag != .kw_and) return self.dilemma_fail(self.current, name, &.{"expects 'tiers <strong> and <moderate>', such as 'tiers 7 and 3'"});
                try self.advance();
                const moderate = try self.take_u32();
                if (moderate == 0 or moderate >= strong or strong > dilemma_mod.MAX_TIER_AT)
                    return self.dilemma_fail(strong_tok, name, &.{std.fmt.comptimePrint("has tiers out of order or out of range; the strong boundary comes first and is at most {d}, and the moderate one is from 1 and below it", .{dilemma_mod.MAX_TIER_AT})});
                tier_bounds = .{ @intCast(strong), @intCast(moderate) };
            } else if (std.mem.eql(u8, directive, "drift")) {
                // `drift cap 3`: the steps this dilemma may move each axis (D-183).
                if (!(self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "cap")))
                    return self.dilemma_fail(self.current, name, &.{"expects 'drift cap <N>'"});
                try self.advance();
                if (drift_cap != null) return self.dilemma_fail(directive_tok, name, &.{"declares its drift cap twice"});
                const cap_tok = self.current;
                const n = try self.take_u32();
                if (n == 0 or n > dilemma_mod.MAX_DRIFT_CAP)
                    return self.dilemma_fail(cap_tok, name, &.{std.fmt.comptimePrint("has a drift cap outside 1 to {d} steps", .{dilemma_mod.MAX_DRIFT_CAP})});
                drift_cap = @intCast(n);
            } else if (std.mem.eql(u8, directive, "strong") or std.mem.eql(u8, directive, "moderate") or std.mem.eql(u8, directive, "neutral")) {
                const neutral = std.mem.eql(u8, directive, "neutral");
                const toward = if (neutral) "" else (try self.expect(.identifier)).slice;
                _ = try self.expect(.colon);
                const line = (try self.expect(.string_literal)).slice;
                _ = try self.expect(.arrow);
                const action = (try self.expect(.identifier)).slice;
                try tiers.append(.{
                    .strength = if (neutral) .neutral else if (std.mem.eql(u8, directive, "strong")) .strong else .moderate,
                    .toward = toward,
                    .response = .{ .line = line, .action = action },
                    .at = directive_tok,
                });
            } else return self.set_error("unknown dilemma directive '{s}'; expected 'actor', 'fires', 'requires', 'unless', 'weighs', 'leans', 'appeals', 'drifts', 'tiers', 'drift cap', 'strong', 'moderate', or 'neutral'", .{directive});
        }
        _ = try self.expect(.dedent);
        if (clauses.items.len == 0)
            return self.dilemma_fail(self.current, name, &.{"needs at least one 'requires' or 'unless' line"});
        const axis_name = axis orelse return self.dilemma_fail(name_tok, name, &.{"needs 'weighs <Axis> against <Axis>'"});
        const counter_name = counter.?;
        if (std.mem.eql(u8, axis_name, counter_name))
            return self.dilemma_fail(name_tok, name, &.{ "weighs '", axis_name, "' against itself" });
        for (appeals.items) |appeal| {
            if (!std.mem.eql(u8, appeal.toward, axis_name) and !std.mem.eql(u8, appeal.toward, counter_name))
                return self.dilemma_fail(appeal.at, name, &.{ "appeals toward '", appeal.toward, "', which it does not weigh; add 'toward <Axis>' naming a weighed axis" });
        }
        for (leans.items, lean_at.items) |lean, at| {
            if (!std.mem.eql(u8, lean.toward, axis_name) and !std.mem.eql(u8, lean.toward, counter_name))
                return self.dilemma_fail(at, name, &.{ "leans toward '", lean.toward, "', which it does not weigh" });
        }

        // Order the tiers from the axis to the counter-axis, refusing a repeat or a gap.
        var responses: [dilemma_mod.TIER_COUNT]?DilemmaResponseDecl = @splat(null);
        for (tiers.items) |tier| {
            const index: usize = switch (tier.strength) {
                .neutral => @backingInt(dilemma_mod.Tier.neutral),
                .strong, .moderate => blk: {
                    const toward_axis = std.mem.eql(u8, tier.toward, axis_name);
                    if (!toward_axis and !std.mem.eql(u8, tier.toward, counter_name))
                        return self.dilemma_fail(tier.at, name, &.{ "has a tier toward '", tier.toward, "', which it does not weigh" });
                    const t: dilemma_mod.Tier = if (tier.strength == .strong)
                        (if (toward_axis) .strong_axis else .strong_counter)
                    else
                        (if (toward_axis) .moderate_axis else .moderate_counter);
                    break :blk @backingInt(t);
                },
            };
            if (responses[index] != null)
                return self.dilemma_fail(tier.at, name, &.{ "gives the ", tier_strength(index), tier_axis(index, axis_name, counter_name), " tier twice" });
            responses[index] = tier.response;
        }
        var ordered: [dilemma_mod.TIER_COUNT]DilemmaResponseDecl = undefined;
        for (responses, 0..) |response, i| {
            ordered[i] = response orelse
                return self.dilemma_fail(name_tok, name, &.{ "has no line for the ", tier_strength(i), tier_axis(i, axis_name, counter_name), " tier" });
        }
        return .{
            .name = name,
            .actor = actor orelse return self.dilemma_fail(name_tok, name, &.{"needs an actor"}),
            .cue = cue orelse return self.dilemma_fail(name_tok, name, &.{"needs a cue, as 'fires <Name>'"}),
            .clauses = try clauses.toOwnedSlice(),
            .axis = axis_name,
            .counter = counter_name,
            .leans = try leans.toOwnedSlice(),
            .drifts = try drifts.toOwnedSlice(),
            .appeals = try appeals.toOwnedSlice(),
            .responses = ordered,
            .tiers = tier_bounds,
            .drift_cap = drift_cap,
        };
    }

    /// A tier as the script writes it, in two pieces: `strong ` + `Justice`, or `neutral` + ``.
    fn tier_strength(index: usize) []const u8 {
        return switch (index) {
            0, 4 => "strong ",
            1, 3 => "moderate ",
            else => "neutral",
        };
    }

    fn tier_axis(index: usize, axis: []const u8, counter: []const u8) []const u8 {
        return switch (index) {
            0, 1 => axis,
            3, 4 => counter,
            else => "",
        };
    }

    /// One message shape for every dilemma diagnostic, so the block adds one formatting
    /// instantiation to the browser module rather than one per message (D-141).
    fn dilemma_fail(self: *Parser, tok: Token, name: []const u8, pieces: []const []const u8) error{UnexpectedToken} {
        var detail: [160]u8 = undefined;
        var len: usize = 0;
        for (pieces) |piece| {
            const n = @min(piece.len, detail.len - len);
            @memcpy(detail[len..][0..n], piece[0..n]);
            len += n;
        }
        return self.error_at(tok, "dilemma '{s}' {s}", .{ name, detail[0..len] });
    }

    /// Finishes `red lines <Character>: <Option>, ...` once `red lines` has been read. The options
    /// run to the end of the line.
    /// Parses one art line or block whose first word, `start`, is already consumed. Returns false
    /// when `start` does not begin one, leaving the token stream untouched.
    fn art_declaration(self: *Parser, ast: *AST, start: Token) !bool {
        const same_line = self.current.line == start.line;
        const word = start.slice;
        if (std.mem.eql(u8, word, "palette") and same_line and self.current.tag == .colon) {
            try self.parse_palette(start);
            return true;
        }
        if (std.mem.eql(u8, word, "cycle") and same_line and self.current.tag == .string_literal) {
            try self.parse_cycle(start);
            return true;
        }
        // Palette effects (P62-05, D-299): a second palette, a shade, and the room fade.
        if (std.mem.eql(u8, word, "palette") and same_line and self.current.tag == .identifier) {
            try self.parse_alt_palette(start);
            return true;
        }
        if (std.mem.eql(u8, word, "shade") and same_line and self.current.tag == .identifier) {
            try self.parse_shade(start);
            return true;
        }
        // `fade music ...` at the top runs as the game starts, as `play score` does (D-305).
        if (std.mem.eql(u8, word, "fade") and same_line and self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "music")) {
            try self.advance();
            try ast.initial_stmts.append(.{ .music_fade = try self.parse_music_fade(start) });
            return true;
        }
        if (std.mem.eql(u8, word, "fade") and same_line and self.current.tag == .number) {
            if (self.fade_at != null) return self.error_at(start, "the room fade is declared twice; a game has one 'fade' line", .{});
            self.fade_at = self.current;
            self.fade = try self.take_u32();
            return true;
        }
        if (std.mem.eql(u8, word, "backdrop") and same_line and self.current.tag == .colon) {
            try self.advance();
            if (ast.scene_defs.items.len == 0) return self.error_at(start, "a backdrop belongs to a scene; put it under a 'scene:' line", .{});
            const scene = &ast.scene_defs.items[ast.scene_defs.items.len - 1];
            if (scene.backdrop != null) return self.error_at(start, "scene '{s}' declares a backdrop twice", .{scene.name});
            scene.backdrop = try self.take_image_name();
            scene.end_line = @max(scene.end_line, @as(u32, @intCast(start.line)));
            return true;
        }
        if (std.mem.eql(u8, word, "layers") and same_line and self.current.tag == .colon) {
            try self.advance();
            if (ast.scene_defs.items.len == 0) return self.error_at(start, "a layer image belongs to a scene; put it under a 'scene:' line", .{});
            const scene = &ast.scene_defs.items[ast.scene_defs.items.len - 1];
            if (scene.layers != null) return self.error_at(start, "scene '{s}' declares a layer image twice", .{scene.name});
            scene.layers = try self.take_image_name();
            scene.end_line = @max(scene.end_line, @as(u32, @intCast(start.line)));
            return true;
        }
        const named = same_line and (self.current.tag == .identifier or self.current.tag == .string_literal);
        if (std.mem.eql(u8, word, "image") and named) {
            try self.parse_image(start);
            return true;
        }
        if (std.mem.eql(u8, word, "sprite") and named) {
            try self.parse_sprite(start);
            return true;
        }
        if (std.mem.eql(u8, word, "look") and named) {
            try self.parse_look(ast, start);
            return true;
        }
        if (std.mem.eql(u8, word, "part") and named) {
            try self.parse_part();
            return true;
        }
        if (std.mem.eql(u8, word, "area") and named) {
            try self.parse_area();
            return true;
        }
        if (std.mem.eql(u8, word, "room") and named) {
            try self.parse_room(start);
            return true;
        }
        if (std.mem.eql(u8, word, "dialogue") and same_line and self.current.tag == .identifier) {
            try self.parse_dialogue(start);
            return true;
        }
        return false;
    }

    /// An image name is one word or a quoted name, so `frames` can follow it on the line.
    fn take_image_name(self: *Parser) !Token {
        if (self.current.tag == .string_literal) return self.expect(.string_literal);
        return self.expect(.identifier);
    }

    fn parse_palette(self: *Parser, start: Token) !void {
        if (self.palette_at != null) return self.error_at(start, "the palette is declared twice; a game has one palette (D-152)", .{});
        self.palette_at = start;
        try self.advance(); // colon
        _ = try self.expect(.indent);
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const code = self.current;
            if (code.tag != .string_literal) return self.set_error("a palette line starts with a quoted colour code, such as \"b\"", .{});
            try self.advance();
            if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "transparent") and self.current.line == code.line) {
                try self.advance();
                try self.palette_src.append(self.allocator, .{ .code = code, .colour = null });
                continue;
            }
            var rgb: [3]u8 = undefined;
            for (&rgb) |*channel| {
                const tok = self.current;
                if (tok.tag != .number or tok.line != code.line)
                    return self.error_at(code, "palette code \"{s}\" needs 'transparent' or three numbers from 0 to 255 for red, green, and blue", .{code.slice});
                const value = std.fmt.parseInt(u32, tok.slice, 10) catch 256;
                if (value > 255) return self.error_at(tok, "palette code \"{s}\" has a colour value of {s}; each of red, green, and blue is 0 to 255", .{ code.slice, tok.slice });
                channel.* = @intCast(value);
                try self.advance();
            }
            try self.palette_src.append(self.allocator, .{ .code = code, .colour = .{ .r = rgb[0], .g = rgb[1], .b = rgb[2] } });
        }
        _ = try self.expect(.dedent);
    }

    /// `palette <Name> [over <frames>]:` and its lines, each a base palette code and the colour
    /// this palette draws it in (D-299). Checked against the base palette once the script is read.
    fn parse_alt_palette(self: *Parser, start: Token) !void {
        const name = try self.expect(.identifier);
        var over: u32 = image_mod.DEFAULT_PALETTE_OVER;
        var over_at: ?Token = null;
        if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "over") and self.current.line == start.line) {
            try self.advance();
            over_at = self.current;
            over = try self.take_u32();
        }
        if (self.current.tag != .colon) return self.error_at(self.current, "palette '{s}' expects ':' and its colours, after an optional 'over <frames>'", .{name.slice});
        try self.advance();
        _ = try self.expect(.indent);
        var entries = std.ArrayListUnmanaged(PaletteEntry).empty;
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const code = self.current;
            if (code.tag != .string_literal) return self.set_error("a line of palette '{s}' starts with a quoted code from the 'palette:' block, such as \"b\"", .{name.slice});
            try self.advance();
            var rgb: [3]u8 = undefined;
            for (&rgb) |*channel| {
                const tok = self.current;
                if (tok.tag != .number or tok.line != code.line)
                    return self.error_at(code, "palette '{s}' gives code \"{s}\" three numbers from 0 to 255 for red, green, and blue", .{ name.slice, code.slice });
                const value = std.fmt.parseInt(u32, tok.slice, 10) catch 256;
                if (value > 255) return self.error_at(tok, "palette '{s}' gives code \"{s}\" a colour value of {s}; each of red, green, and blue is 0 to 255", .{ name.slice, code.slice, tok.slice });
                channel.* = @intCast(value);
                try self.advance();
            }
            try entries.append(self.allocator, .{ .code = code, .colour = .{ .r = rgb[0], .g = rgb[1], .b = rgb[2] } });
        }
        _ = try self.expect(.dedent);
        try self.alt_palette_srcs.append(self.allocator, .{ .at = start, .name = name, .over = over, .over_at = over_at, .entries = try entries.toOwnedSlice(self.allocator) });
    }

    /// `shade <Name>: "c" "c" ... to <percent>` (D-299).
    fn parse_shade(self: *Parser, start: Token) !void {
        const name = try self.expect(.identifier);
        if (self.current.tag != .colon) return self.error_at(self.current, "shade '{s}' expects ':', its quoted palette codes, and 'to <percent>'", .{name.slice});
        try self.advance();
        var codes = std.ArrayListUnmanaged(Token).empty;
        while (self.current.line == start.line and self.current.tag == .string_literal) {
            try codes.append(self.allocator, self.current);
            try self.advance();
        }
        if (codes.items.len == 0 or self.current.line != start.line or self.current.tag != .kw_to)
            return self.error_at(if (self.current.line == start.line) self.current else name, "shade '{s}' takes quoted palette codes, then 'to <percent>', on one line", .{name.slice});
        try self.advance();
        const percent_at = self.current;
        const percent = try self.take_u32();
        if (self.current.line == start.line and self.current.tag != .newline and self.current.tag != .eof)
            return self.error_at(self.current, "shade '{s}' ends after its percent", .{name.slice});
        try self.shade_srcs.append(self.allocator, .{ .at = start, .name = name, .codes = try codes.toOwnedSlice(self.allocator), .percent = percent, .percent_at = percent_at });
    }

    /// The base palette index of `code`, or an error that names what was being declared.
    fn palette_code_index(self: *Parser, code: Token, what: []const u8, name: []const u8) !usize {
        const index = for (self.palette_src.items, 0..) |entry, pi| {
            if (std.mem.eql(u8, entry.code.slice, code.slice)) break pi;
        } else return self.error_at(code, "{s} '{s}' uses code \"{s}\", which the palette does not declare", .{ what, name, code.slice });
        if (index == 0) return self.error_at(code, "{s} '{s}' uses the transparent code \"{s}\", which is never drawn", .{ what, name, code.slice });
        return index;
    }

    /// Shades, second palettes, and the fade, checked against the base palette (D-299).
    fn resolve_palette_effects(self: *Parser, palette: []const image_mod.Colour) !struct { shades: []const ShadeBinding, palettes: []const PaletteBinding, fade: u16 } {
        var fade: u16 = 0;
        if (self.fade) |f| {
            if (f == 0 or f > image_mod.MAX_DURATION) return self.error_at(self.fade_at.?, "the room fade is {d} display frames; use 1 to {d}", .{ f, image_mod.MAX_DURATION });
            fade = @intCast(f);
        }
        if ((self.shade_srcs.items.len > 0 or self.alt_palette_srcs.items.len > 0) and self.palette_src.items.len == 0) {
            const at = if (self.shade_srcs.items.len > 0) self.shade_srcs.items[0].at else self.alt_palette_srcs.items[0].at;
            return self.error_at(at, "a shade or a second palette needs a 'palette:' declaration", .{});
        }
        if (self.shade_srcs.items.len > image_mod.MAX_SHADES) return self.error_at(self.shade_srcs.items[image_mod.MAX_SHADES].at, "a game has at most {d} shades", .{image_mod.MAX_SHADES});
        if (self.alt_palette_srcs.items.len > image_mod.MAX_PALETTES) return self.error_at(self.alt_palette_srcs.items[image_mod.MAX_PALETTES].at, "a game has at most {d} second palettes", .{image_mod.MAX_PALETTES});
        const shades = try self.allocator.alloc(ShadeBinding, self.shade_srcs.items.len);
        for (self.shade_srcs.items, shades, 0..) |src, *out, si| {
            for (self.shade_srcs.items[0..si]) |prior| if (std.mem.eql(u8, prior.name.slice, src.name.slice))
                return self.error_at(src.name, "two shades are named '{s}'; a name turns one shade on", .{src.name.slice});
            if (src.percent > 100) return self.error_at(src.percent_at, "shade '{s}' darkens to {d}%; use 0 to 100", .{ src.name.slice, src.percent });
            const colours = try self.allocator.alloc(image_mod.Colour, src.codes.len);
            for (src.codes, colours, 0..) |code, *c, j| {
                c.* = palette[try self.palette_code_index(code, "shade", src.name.slice)];
                for (colours[0..j]) |prior| if (std.meta.eql(prior, c.*))
                    return self.error_at(code, "shade '{s}' names colour {d} {d} {d} (\"{s}\") twice", .{ src.name.slice, c.r, c.g, c.b, code.slice });
            }
            out.* = .{ .name = src.name.slice, .percent = @intCast(src.percent), .colours = colours };
        }
        const palettes = try self.allocator.alloc(PaletteBinding, self.alt_palette_srcs.items.len);
        for (self.alt_palette_srcs.items, palettes, 0..) |src, *out, pi| {
            for (self.alt_palette_srcs.items[0..pi]) |prior| if (std.mem.eql(u8, prior.name.slice, src.name.slice))
                return self.error_at(src.name, "two palettes are named '{s}'; a name picks one palette", .{src.name.slice});
            if (src.over > image_mod.MAX_DURATION) return self.error_at(src.over_at.?, "palette '{s}' blends over {d} display frames; use 0 to {d}", .{ src.name.slice, src.over, image_mod.MAX_DURATION });
            if (src.entries.len == 0) return self.error_at(src.name, "palette '{s}' gives no colours; list a base code and its new colour on each line", .{src.name.slice});
            const recolours = try self.allocator.alloc(image_mod.Recolour, src.entries.len);
            for (src.entries, recolours, 0..) |entry, *r, j| {
                const from = palette[try self.palette_code_index(entry.code, "palette", src.name.slice)];
                // Two codes painted in one colour are one colour on screen, so a palette cannot
                // draw them apart.
                for (recolours[0..j]) |prior| if (std.meta.eql(prior.from, from))
                    return self.error_at(entry.code, "palette '{s}' recolours {d} {d} {d} (\"{s}\") twice; codes of one colour take one new colour", .{ src.name.slice, from.r, from.g, from.b, entry.code.slice });
                r.* = .{ .from = from, .to = entry.colour.? };
            }
            out.* = .{ .name = src.name.slice, .over = @intCast(src.over), .recolours = recolours };
        }
        return .{ .shades = shades, .palettes = palettes, .fade = fade };
    }

    fn parse_cycle(self: *Parser, start: Token) !void {
        var codes = std.ArrayListUnmanaged(Token).empty;
        while (self.current.line == start.line and self.current.tag == .string_literal) {
            try codes.append(self.allocator, self.current);
            try self.advance();
        }
        var every: u32 = image_mod.DEFAULT_CYCLE_INTERVAL;
        var every_at: ?Token = null;
        if (self.current.line == start.line and self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "every")) {
            try self.advance();
            if (self.current.line != start.line) return self.set_error("a colour cycle expects a whole number after 'every'", .{});
            every_at = self.current;
            every = try self.take_u32();
        }
        if (self.current.line == start.line and self.current.tag != .newline and self.current.tag != .eof) {
            return self.error_at(self.current, "a colour cycle takes quoted palette codes and an optional 'every <N>' on one line", .{});
        }
        try self.cycle_srcs.append(self.allocator, .{
            .at = start,
            .codes = try codes.toOwnedSlice(self.allocator),
            .every = every,
            .every_at = every_at,
        });
    }

    fn parse_image(self: *Parser, start: Token) !void {
        const name_tok = try self.take_image_name();
        var src = ImageSource{ .name = name_tok.slice, .at = name_tok, .rows = &.{} };
        try self.image_from(&src, start);
        if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "frames") and self.current.line == start.line) {
            src.frames_at = self.current;
            try self.advance();
            // `12x20` lexes as the number 12 and the word x20; `12 x 20` is accepted too.
            src.frame_width = try self.take_u32();
            const x_tok = self.current;
            if (x_tok.tag != .identifier or x_tok.slice.len == 0 or x_tok.slice[0] != 'x')
                return self.error_at(x_tok, "image '{s}' expects 'frames <width>x<height>', such as 'frames 16x24'", .{src.name});
            try self.advance();
            if (x_tok.slice.len > 1) {
                src.frame_height = std.fmt.parseInt(u32, x_tok.slice[1..], 10) catch
                    return self.error_at(x_tok, "image '{s}' expects 'frames <width>x<height>', such as 'frames 16x24'", .{src.name});
            } else src.frame_height = try self.take_u32();
        }
        try self.image_from(&src, start);
        if (src.file != null) {
            for (self.image_srcs.items) |prior| {
                if (std.mem.eql(u8, prior.name, src.name)) return self.error_at(name_tok, "image '{s}' is declared twice", .{src.name});
            }
            try self.image_srcs.append(self.allocator, src);
            return;
        }
        if (self.current.tag != .colon) return self.error_at(self.current, "image '{s}' expects ':' and its pixel rows below it, or 'from \"<file>.png\"'", .{src.name});
        try self.advance();
        if (self.current.tag != .indent) return self.error_at(name_tok, "image '{s}' has no pixel rows; list them indented below it, one quoted row per line", .{src.name});
        try self.advance();
        var rows = std.array_list.Managed(Token).init(self.allocator);
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            if (self.current.tag != .string_literal) return self.set_error("image '{s}' rows are quoted strings of palette codes", .{src.name});
            try rows.append(self.current);
            try self.advance();
        }
        _ = try self.expect(.dedent);
        src.rows = try rows.toOwnedSlice();
        for (self.image_srcs.items) |prior| {
            if (std.mem.eql(u8, prior.name, src.name)) return self.error_at(name_tok, "image '{s}' is declared twice", .{src.name});
        }
        try self.image_srcs.append(self.allocator, src);
    }

    /// `from "<file>"` on the image's line, before or after `frames`.
    fn image_from(self: *Parser, src: *ImageSource, start: Token) !void {
        if (src.file != null) return;
        if (!(self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "from") and self.current.line == start.line)) return;
        try self.advance();
        if (self.current.tag != .string_literal) return self.error_at(self.current, "image '{s}' expects a quoted file name after 'from'", .{src.name});
        src.file = self.current;
        try self.advance();
    }

    /// Reads and decodes one `image X from "file"`. With a declared palette (`rule`, its colours
    /// after the transparent entry), every opaque pixel must be one of them (D-166).
    fn image_from_file(self: *Parser, src: ImageSource, rule: ?[]const image_mod.Colour) !struct { width: usize, height: usize, pixels: []image_mod.Pixel } {
        const file_tok = src.file.?;
        const path = file_tok.slice;
        // A game's browser runtime never decodes PNG (D-151), so this path is compiled out of
        // freestanding builds unless the build's root opts in, as only the Studio does (D-193).
        const no_files = comptime !reads_image_files(@import("builtin").os.tag, root_reads_image_files());
        const files = (if (no_files) null else self.files) orelse return self.error_at(file_tok, "image '{s}' reads \"{s}\", which only a compile from the command line can do; 'bespoke import' writes its rows into the script instead", .{ src.name, path });
        const bytes = files.read(files.context, self.allocator, path) catch |err|
            return self.error_at(file_tok, "image '{s}' cannot read \"{s}\" ({s})", .{ src.name, path, @errorName(err) });
        const rgba = png_mod.decode(self.allocator, bytes) catch |err| {
            const why: []const u8 = switch (err) {
                error.PngSignature => "it is not a PNG",
                error.PngChecksum, error.PngTruncated, error.PngCorrupt => "it is damaged",
                error.PngTooLarge => std.fmt.comptimePrint("it is larger than a sheet may be ({d} on a side, {d} pixels)", .{ image_mod.MAX_SHEET_SIDE, image_mod.MAX_SHEET_PIXELS }),
                error.PngInterlaced => "it is interlaced; save it without interlacing",
                error.PngUnsupported => "it uses 16-bit channels or a chunk this engine does not read; save it with 8-bit channels",
                error.PngMissingPalette => "it is indexed but has no palette",
                error.OutOfMemory => return error.OutOfMemory,
            };
            return self.error_at(file_tok, "image '{s}' cannot use \"{s}\": {s}", .{ src.name, path, why });
        };
        var where = art_import.Where{};
        const pixels = art_import.to_pixels(self.allocator, rgba, rule, &where) catch |err| switch (err) {
            error.PartialTransparency => return self.error_at(file_tok, "image '{s}': pixel ({d}, {d}) of \"{s}\" is partly transparent; art pixels are opaque or fully transparent (D-166)", .{ src.name, where.x, where.y, path }),
            error.NotInPalette => {
                const c = rgba.pixels[(@as(usize, where.y) * rgba.width + where.x) * 4 ..][0..3];
                return self.error_at(file_tok, "image '{s}': pixel ({d}, {d}) of \"{s}\" is {d} {d} {d}, which the script's 'palette:' does not hold; add it or recolour the pixel (D-166)", .{ src.name, where.x, where.y, path, c[0], c[1], c[2] });
            },
            error.OutOfMemory => return error.OutOfMemory,
        };
        return .{ .width = rgba.width, .height = rgba.height, .pixels = pixels };
    }

    /// `area <Prop>: x y w h`, a rectangle in art pixels on the prop's scene (P46-05, D-158).
    fn parse_area(self: *Parser) !void {
        const at = self.current;
        const target = try self.parse_name();
        if (self.current.tag != .colon) return self.error_at(self.current, "area '{s}' expects ':' and x, y, width, and height in art pixels", .{target});
        try self.advance();
        var v: [4]u32 = undefined;
        for (&v) |*n| {
            if (self.current.tag != .number or self.current.line != at.line)
                return self.error_at(at, "area '{s}' expects ':' and x, y, width, and height in art pixels", .{target});
            n.* = try self.take_u32();
        }
        if (v[2] == 0 or v[3] == 0 or
            @as(u64, v[0]) + v[2] > image_mod.MAX_ROOM_WIDTH or
            @as(u64, v[1]) + v[3] > image_mod.ART_HEIGHT)
            return self.error_at(at, "area '{s}' is {d}x{d} at ({d}, {d}); an area is at least 1x1 and inside the widest room, {d}x{d} (D-308)", .{ target, v[2], v[3], v[0], v[1], image_mod.MAX_ROOM_WIDTH, image_mod.ART_HEIGHT });
        for (self.area_srcs.items) |prior| {
            if (std.mem.eql(u8, prior.target, target)) return self.error_at(at, "'{s}' has two areas; declare one", .{target});
        }
        try self.area_srcs.append(self.allocator, .{ .target = target, .x = @intCast(v[0]), .y = @intCast(v[1]), .w = @intCast(v[2]), .h = @intCast(v[3]), .at = at });
    }

    fn parse_sprite(self: *Parser, start: Token) !void {
        _ = start;
        const at = self.current;
        const target = try self.parse_name();
        if (self.current.tag != .colon) return self.error_at(self.current, "sprite '{s}' expects ':' and the image it is drawn from", .{target});
        try self.advance();
        var src = SpriteSource{ .target = target, .at = at, .image = try self.take_image_name() };
        src.animations = try self.parse_animations("sprite", target, &src.mirror);
        for (self.sprite_srcs.items) |prior| {
            if (std.mem.eql(u8, prior.target, target)) return self.error_at(at, "'{s}' has two sprites; declare one", .{target});
        }
        try self.sprite_srcs.append(self.allocator, src);
    }

    /// The loop a `walk <dir>` or `stand <dir>` names (D-155, D-281): `up`, `down`, `left`,
    /// `right`, or a diagonal such as `up-left`.
    fn direction_word(word: []const u8) ?image_mod.Direction {
        const words = [_][]const u8{ "up", "down", "left", "right", "up-left", "up-right", "down-left", "down-right" };
        for (words, 0..) |w, k| if (std.mem.eql(u8, word, w)) return @enumFromInt(k);
        return null;
    }

    /// `idle`, `walk <dir>`, `stand <dir>`, `talk`, or `talk <dir>` (D-298) at the current
    /// token, the words a loop line and a `mirror` line start with.
    fn parse_loop_name(self: *Parser, what: []const u8, owner: []const u8) !image_mod.Anim {
        const anim_tok = self.current;
        try self.advance();
        if (anim_tok.tag == .identifier and std.mem.eql(u8, anim_tok.slice, "idle")) return .idle;
        const is_walk = anim_tok.tag == .kw_walk;
        const is_stand = anim_tok.tag == .identifier and std.mem.eql(u8, anim_tok.slice, "stand");
        const is_talk = anim_tok.tag == .identifier and std.mem.eql(u8, anim_tok.slice, "talk");
        if (!is_walk and !is_stand and !is_talk) return self.error_at(anim_tok, "{s} '{s}' has animations 'idle', 'walk <direction>', 'stand <direction>', and 'talk', not '{s}'", .{ what, owner, anim_tok.slice });
        // A plain `talk` plays whichever way the speaker faces.
        if (is_talk and (self.current.tag == .colon or self.current.tag == .newline or self.current.tag == .dedent or self.current.tag == .eof)) return .talk;
        const dir_tok = self.current;
        try self.advance();
        const dir = direction_word(dir_tok.slice) orelse return self.error_at(dir_tok, "{s} '{s}' {s}s up, down, left, right, up-left, up-right, down-left, or down-right, not '{s}'", .{ what, owner, anim_tok.slice, dir_tok.slice });
        return if (is_walk) image_mod.Anim.walk(dir) else if (is_stand) image_mod.Anim.stand(dir) else image_mod.Anim.talking(dir);
    }

    /// The indented loop lines under a sprite or look (P46-03, P48-11, P60-04, P62-04): `idle:`,
    /// `walk <dir>:`, `stand <dir>:`, `talk:`, and `talk <dir>:`, each a list of frames, or `mirror <loop>` to draw
    /// another loop of the same block flipped left to right (D-281). `mirror` lines are resolved
    /// once the block is read, so a mirror may name a loop declared below it.
    fn parse_animations(self: *Parser, what: []const u8, owner: []const u8, mirror: *image_mod.MirrorSet) ![image_mod.ANIM_COUNT][]const StepSource {
        var animations: [image_mod.ANIM_COUNT][]const StepSource = @splat(@as([]const StepSource, &.{}));
        const Mirror = struct { slot: image_mod.Anim, of: image_mod.Anim, at: Token };
        var mirrors: [image_mod.ANIM_COUNT]Mirror = undefined;
        var mirror_count: usize = 0;
        if (self.current.tag != .indent) return animations;
        try self.advance();
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            const anim_tok = self.current;
            const anim = try self.parse_loop_name(what, owner);
            const slot = &animations[@intFromEnum(anim)];
            const already = slot.len > 0 or for (mirrors[0..mirror_count]) |m| {
                if (m.slot == anim) break true;
            } else false;
            if (already) return self.error_at(anim_tok, "{s} '{s}' declares the '{s}' animation twice", .{ what, owner, anim.words() });
            _ = try self.expect(.colon);
            if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "mirror")) {
                const mirror_tok = self.current;
                try self.advance();
                const of = try self.parse_loop_name(what, owner);
                if (of == anim) return self.error_at(mirror_tok, "{s} '{s}' mirrors '{s}' onto itself; name another loop", .{ what, owner, anim.words() });
                mirrors[mirror_count] = .{ .slot = anim, .of = of, .at = mirror_tok };
                mirror_count += 1;
                if (self.current.tag == .newline) try self.advance();
                continue;
            }
            var steps = std.array_list.Managed(StepSource).init(self.allocator);
            while (true) {
                const frame_tok = self.current;
                const frame = try self.take_u32();
                // Six display frames is ten frames a second (D-152).
                var duration: u32 = 6;
                if (self.current.tag == .kw_for) {
                    try self.advance();
                    const dur_tok = self.current;
                    duration = try self.take_u32();
                    if (duration == 0 or duration > image_mod.MAX_DURATION)
                        return self.error_at(dur_tok, "{s} '{s}' shows a frame for {d} display frames; use 1 to {d}", .{ what, owner, duration, image_mod.MAX_DURATION });
                }
                try steps.append(.{ .frame = frame, .duration = duration, .at = frame_tok });
                if (steps.items.len > image_mod.MAX_STEPS)
                    return self.error_at(frame_tok, "{s} '{s}' has more than {d} steps in one animation", .{ what, owner, image_mod.MAX_STEPS });
                if (self.current.tag != .comma) break;
                try self.advance();
            }
            slot.* = try steps.toOwnedSlice();
        }
        _ = try self.expect(.dedent);
        // A mirror draws the frames of a loop that has its own, flipped; mirroring a mirror
        // would only flip it back, so it is refused.
        for (mirrors[0..mirror_count]) |m| {
            const frames = animations[@intFromEnum(m.of)];
            if (frames.len == 0) return self.error_at(m.at, "{s} '{s}' mirrors '{s}', which has no frames of its own in this block", .{ what, owner, m.of.words() });
            animations[@intFromEnum(m.slot)] = frames;
            mirror.* |= image_mod.bit(m.slot);
        }
        return animations;
    }

    /// `look <Name>: <Image>` and its animations (P48-11, D-181).
    fn parse_look(self: *Parser, ast: *AST, start: Token) !void {
        const at = self.current;
        const name = try self.parse_name();
        if (self.current.tag != .colon) return self.error_at(self.current, "look '{s}' expects ':' and the image it shows", .{name});
        try self.advance();
        // `look <Thing>: "text"` is a prop's LOOK text, not an appearance (P50-14, D-214).
        if (self.current.tag == .string_literal) {
            const text = (try self.expect(.string_literal)).slice;
            if (text.len == 0) return self.error_at(at, "'{s}' needs words for LOOK to say, such as look {s}: \"...\"", .{ name, name });
            for (ast.look_texts.items) |prior| {
                if (std.mem.eql(u8, prior.entity, name)) return self.error_at(at, "LOOK text for '{s}' is given twice", .{name});
            }
            try ast.look_texts.append(self.allocator, .{ .entity = name, .text = text, .line = @intCast(start.line) });
            return;
        }
        var src = LookSource{ .name = name, .at = at, .image = try self.take_image_name() };
        src.animations = try self.parse_animations("look", name, &src.mirror);
        for (self.look_srcs.items) |prior| {
            if (std.mem.eql(u8, prior.name, name)) return self.error_at(at, "look '{s}' is declared twice", .{name});
        }
        try self.look_srcs.append(self.allocator, src);
    }

    fn take_part_name(self: *Parser) ![]const u8 {
        if (self.current.tag == .string_literal) {
            const s = self.current.slice;
            try self.advance();
            return s;
        }
        return (try self.expect(.identifier)).slice;
    }

    /// `part <Part> of <Host> at <dx> <dy>`, the offset in art pixels (P48-11, D-181).
    fn parse_part(self: *Parser) !void {
        const at = self.current;
        // Single identifier or quoted string: `parse_name` would consume `of`.
        const part = try self.take_part_name();
        if (self.current.tag != .identifier or !std.mem.eql(u8, self.current.slice, "of"))
            return self.error_at(self.current, "part '{s}' expects 'of <host> at <x> <y>'", .{part});
        try self.advance();
        const host = try self.take_part_name();
        if (self.current.tag != .identifier or !std.mem.eql(u8, self.current.slice, "at"))
            return self.error_at(self.current, "part '{s}' expects 'at <x> <y>' after its host", .{part});
        try self.advance();
        var offset: [2]i16 = undefined;
        for (&offset) |*v| {
            // `-18` is one number token (the lexer reads a minus before a digit as its sign).
            const tok = try self.expect(.number);
            const n = std.fmt.parseInt(i32, tok.slice, 10) catch return self.error_at(tok, "invalid integer '{s}'", .{tok.slice});
            if (@abs(n) > image_mod.MAX_PART_OFFSET) return self.error_at(tok, "part '{s}' sits at most {d} art pixels from its host", .{ part, image_mod.MAX_PART_OFFSET });
            v.* = @intCast(n);
        }
        if (std.mem.eql(u8, part, host)) return self.error_at(at, "part '{s}' cannot be its own host", .{part});
        for (self.part_srcs.items) |prior| {
            if (std.mem.eql(u8, prior.part, part)) return self.error_at(at, "'{s}' is a part twice; declare one", .{part});
        }
        try self.part_srcs.append(self.allocator, .{ .part = part, .host = host, .dx = offset[0], .dy = offset[1], .at = at });
    }

    fn image_index(self: *Parser, tok: Token, what: []const u8, owner: []const u8) !u16 {
        for (self.image_srcs.items, 0..) |src, i| {
            if (std.mem.eql(u8, src.name, tok.slice)) return @intCast(i);
        }
        var hints = Suggestions{};
        for (self.image_srcs.items) |src| hints.consider(tok.slice, src.name);
        self.suggestion = hints.result();
        return self.error_at(tok, "{s} '{s}' names image '{s}', which is not declared", .{ what, owner, tok.slice });
    }

    /// Turns the art declarations into pixels and bindings, naming the first thing
    /// wrong at its own line. Runs once the whole script is read, so declarations may come in
    /// any order (P46-03, D-155).
    fn count_item(self: *Parser, kind: limits_mod.Kind, value: usize, at: Token) !void {
        try self.counted.append(self.allocator, .{ .kind = kind, .value = value, .at = at });
    }

    /// `limit <name> N` (P48-13, D-183): the name is one of the ten ceilings, and N lies
    /// between its default and its safety cap.
    fn parse_limit(self: *Parser, start: Token) !void {
        const name_tok = self.current;
        try self.advance();
        const kind = limits_mod.find(name_tok.slice) orelse {
            var hints = Suggestions{};
            for (limits_mod.ENTRIES) |entry| hints.consider(name_tok.slice, entry.name);
            self.suggestion = hints.result();
            return self.error_at(name_tok, "there is no limit on '{s}'; a script may raise goals, needs, decisions, options, dilemmas, axes, spells, words, hints, or commands", .{name_tok.slice});
        };
        const entry = limits_mod.ENTRIES[@intFromEnum(kind)];
        const number = self.current;
        if (number.tag != .number or number.line != start.line) return self.error_at(number, "'limit {s}' needs a whole number, such as 'limit {s} {d}'", .{ entry.name, entry.name, entry.default * 2 });
        const value = try self.take_u32();
        if (value < entry.default or value > limits_mod.cap_of(kind))
            return self.error_at(number, "'limit {s}' is {d}; it may raise the default of {d} {s} up to {d}", .{ entry.name, value, entry.default, entry.counts, limits_mod.cap_of(kind) });
        for (self.limit_lines.items) |prior| {
            if (prior.kind == kind) return self.error_at(start, "'limit {s}' is declared twice", .{entry.name});
        }
        try self.limit_lines.append(self.allocator, .{ .kind = kind, .value = value, .at = start });
    }

    /// Whether a `player` or `party` line names `name`.
    fn is_player_name(ast: *const AST, name: []const u8) bool {
        if (ast.player) |p| if (std.mem.eql(u8, p.entity, name)) return true;
        for (ast.party.items) |who| if (std.mem.eql(u8, who, name)) return true;
        return false;
    }

    /// `look <Player>: "text"` answers LOOK AT ME (P74-25, D-378). The player is no prop, so the
    /// line stands for `on cue LooksAt(<Player>, <Player>): narrate "text"`. As the exact handler
    /// it beats a general `LooksAt(who, thing)`; an unguarded exact one of the script's own beside
    /// it is refused. Added last, so the script's guarded ones go first.
    fn add_self_looks(self: *Parser, ast: *AST) !void {
        for (ast.look_texts.items) |lt| {
            if (!is_player_name(ast, lt.entity)) continue;
            for (ast.cue_handlers.items) |h| {
                if (!std.mem.eql(u8, h.cue_name, "LooksAt") or h.params.len != 2 or h.where_patterns.len > 0) continue;
                if (!std.mem.eql(u8, h.params[0], lt.entity) or !std.mem.eql(u8, h.params[1], lt.entity)) continue;
                return self.error_line(lt.line, "look {s} and 'on cue LooksAt({s}, {s})' both answer LOOK AT ME; keep one", .{ lt.entity, lt.entity, lt.entity });
            }
            const params = try self.allocator.alloc([]const u8, 2);
            params[0] = lt.entity;
            params[1] = lt.entity;
            const body = try self.allocator.alloc(Stmt, 1);
            body[0] = .{ .say = .{ .speaker = STAGE_SPEAKER, .text = lt.text, .line = lt.line } };
            try ast.cue_handlers.append(.{ .cue_name = "LooksAt", .params = params, .where_patterns = &.{}, .body = body, .line = lt.line });
        }
    }

    /// Every counted item against its limit, in source order of the items, so the first one
    /// past a limit is the one named.
    /// The player is in some scene's cast, and LOOK text belongs to some scene's prop (D-214).
    fn check_player_and_looks(self: *Parser, ast: *const AST) !void {
        if (ast.player) |p| {
            if (!listed_in(ast, p.entity, .cast)) return self.error_line(p.line, "player '{s}' is in no scene's cast", .{p.entity});
        }
        // Each party member is cast, and a named player is one of them (D-222).
        for (ast.party.items) |who| {
            if (!listed_in(ast, who, .cast)) return self.error_line(ast.party_line, "party member '{s}' is in no scene's cast", .{who});
        }
        if (ast.player) |p| if (ast.party.items.len > 0) {
            for (ast.party.items) |who| {
                if (std.mem.eql(u8, who, p.entity)) break;
            } else return self.error_line(p.line, "player '{s}' is not in the party", .{p.entity});
        };
        for (ast.look_texts.items) |lt| {
            if (is_player_name(ast, lt.entity)) continue;
            if (!listed_in(ast, lt.entity, .props)) return self.error_line(lt.line, "LOOK text names '{s}', which is no scene's prop and not the player", .{lt.entity});
        }
        // A region groups scenes and is not one itself (P59-03, D-273).
        for (ast.regions.items) |rg| {
            if (is_scene(ast, rg.name)) return self.error_line(rg.line, "region '{s}' has a scene's name; name the region apart from its rooms", .{rg.name});
            for (ast.regions.items) |other| if (std.mem.eql(u8, other.name, rg.name) and other.line != rg.line)
                return self.error_line(rg.line, "region '{s}' is declared twice", .{rg.name});
            for (rg.rooms) |room| {
                if (!is_scene(ast, room)) return self.error_line(rg.line, "region '{s}' lists '{s}', which is no scene", .{ rg.name, room });
            }
        }
        // A response answers a cue the parser can produce: an engine verb or a script command
        // (P59-02, D-272). `LooksAt` belongs to `look <Prop>: "text"`.
        for (ast.responses.items) |r| {
            // A spoken line is a handler (D-276), which may name an item or a mark, as any can.
            if (r.speaker.len == 0 and !listed_in(ast, r.entity, .props) and !listed_in(ast, r.entity, .cast)) return self.error_line(r.line, "respond names '{s}', which is no scene's prop or cast", .{r.entity});
            if (r.cue.len == 0) continue;
            if (std.mem.eql(u8, r.cue, "LooksAt") and r.speaker.len == 0) return self.error_line(r.line, "'{s}' answers LooksAt with a look line, such as look {s}: \"...\"", .{ r.entity, r.entity });
            if (!response_cue_known(ast, r.cue)) return self.error_line(r.line, "respond '{s}' names cue '{s}', which no verb produces; declare a 'command {s}: \"...\"' line or use an engine verb such as Takes", .{ r.entity, r.cue, r.cue });
        }
        for (ast.speeds.items) |sp| {
            if (!listed_in(ast, sp.actor, .cast)) return self.error_line(sp.line, "speed names '{s}', who is in no scene's cast", .{sp.actor});
        }
    }

    /// True when `name` is a top-level routine or one inside a path (D-225).
    fn routine_declared(ast: *const AST, name: []const u8) bool {
        for (ast.routines.items) |r| if (std.mem.eql(u8, r.name, name)) return true;
        for (ast.paths.items) |p| for (p.routines) |r| if (std.mem.eql(u8, r.name, name)) return true;
        return false;
    }

    fn is_scene(ast: *const AST, name: []const u8) bool {
        for (ast.scenes.items) |sc| if (std.mem.eql(u8, sc, name)) return true;
        return false;
    }

    fn response_cue_known(ast: *const AST, cue: []const u8) bool {
        for (command_mod.DEFAULT_FRAMES) |f| if (std.mem.eql(u8, f.cue, cue)) return true;
        for (ast.commands.items) |c| if (std.mem.eql(u8, c.cue, cue)) return true;
        return false;
    }

    fn listed_in(ast: *const AST, name: []const u8, comptime which: enum { cast, props }) bool {
        for (ast.scene_defs.items) |sc| {
            const list = if (which == .cast) sc.cast.items else sc.props.items;
            for (list) |c| if (std.mem.eql(u8, c, name)) return true;
        }
        return false;
    }

    fn check_limits(self: *Parser) !void {
        var limits = limits_mod.Limits{};
        for (self.limit_lines.items) |line| limits.values[@intFromEnum(line.kind)] = line.value;
        for (self.counted.items) |item| {
            const limit = limits.get(item.kind);
            if (item.value <= limit) continue;
            const entry = limits_mod.ENTRIES[@intFromEnum(item.kind)];
            // Suggest the limit the whole script needs, not just this item, so following the
            // help clears every item of the kind at once.
            var needed = item.value;
            for (self.counted.items) |other| if (other.kind == item.kind) {
                needed = @max(needed, other.value);
            };
            return self.error_at(item.at, "{d} {s} is past the limit of {d}; add 'limit {s} {d}' to raise it, up to {d} (D-183)", .{ item.value, entry.counts, limit, entry.name, needed, limits_mod.cap_of(item.kind) });
        }
    }

    fn resolve_art(self: *Parser, ast: *AST) !void {
        var palette = std.ArrayListUnmanaged(image_mod.Colour).empty;
        var code_width: usize = 0;
        for (self.palette_src.items, 0..) |entry, i| {
            const code = entry.code.slice;
            if (i == 0 and entry.colour != null)
                return self.error_at(entry.code, "the palette's first line is its transparent code, such as '\".\" transparent'; index 0 is never drawn", .{});
            if (i > 0 and entry.colour == null)
                return self.error_at(entry.code, "only the palette's first line is transparent", .{});
            if (code.len == 0 or code.len > 2) return self.error_at(entry.code, "palette code \"{s}\" is one or two characters", .{code});
            for (code) |c| if (c <= ' ' or c > '~' or c == '"') return self.error_at(entry.code, "palette code \"{s}\" uses a character a code cannot hold; use printable characters other than a space", .{code});
            if (i == 0) code_width = code.len else if (code.len != code_width)
                return self.error_at(entry.code, "palette code \"{s}\" is {d} characters wide, but the first code is {d}; every code is the same width", .{ code, code.len, code_width });
            for (self.palette_src.items[0..i]) |prior| if (std.mem.eql(u8, prior.code.slice, code))
                return self.error_at(entry.code, "palette code \"{s}\" is declared twice", .{code});
            if (i == image_mod.MAX_COLOURS) return self.error_at(entry.code, "the palette has more than {d} colours (D-152)", .{image_mod.MAX_COLOURS});
            try palette.append(self.allocator, entry.colour orelse .{ .r = 0, .g = 0, .b = 0 });
        }
        // A declared palette is the style rule PNG colours must follow; a script whose art all
        // comes from files may declare none, and its PNGs keep every colour (D-166).
        const rule: ?[]const image_mod.Colour = if (palette.items.len > 0) palette.items[1..] else null;

        var images = std.array_list.Managed(image_mod.Image).init(self.allocator);
        var total_pixels: usize = 0;
        for (self.image_srcs.items) |src| {
            image_mod.validate_name(src.name) catch return self.error_at(src.at, "image name '{s}' is 1 to {d} printable characters", .{ src.name, image_mod.MAX_NAME });
            const decoded = if (src.file != null) try self.image_from_file(src, rule) else null;
            if (decoded == null and self.palette_src.items.len == 0) return self.error_at(src.at, "image '{s}' needs a 'palette:' declaration for its codes", .{src.name});
            const first = if (decoded == null) src.rows[0] else src.at;
            if (decoded == null and (first.slice.len == 0 or first.slice.len % code_width != 0))
                return self.error_at(first, "image '{s}' has a row of {d} characters, which is not a whole number of {d}-character codes", .{ src.name, first.slice.len, code_width });
            const width = if (decoded) |d| d.width else first.slice.len / code_width;
            const height = if (decoded) |d| d.height else src.rows.len;
            const fw: usize = if (src.frames_at == null) width else src.frame_width;
            const fh: usize = if (src.frames_at == null) height else src.frame_height;
            const size_at = src.frames_at orelse src.at;
            if (width > image_mod.MAX_SHEET_SIDE or height > image_mod.MAX_SHEET_SIDE or width * height > image_mod.MAX_SHEET_PIXELS)
                return self.error_at(src.at, "image '{s}' is {d}x{d}; a sheet is at most {d} on a side and {d} pixels", .{ src.name, width, height, image_mod.MAX_SHEET_SIDE, image_mod.MAX_SHEET_PIXELS });
            total_pixels += width * height;
            if (total_pixels > image_mod.MAX_ART_PIXELS)
                return self.error_at(src.at, "image '{s}' takes the game's art past {d} pixels in all (D-182)", .{ src.name, image_mod.MAX_ART_PIXELS });
            if (fw == 0 or fh == 0 or fw > image_mod.MAX_ROOM_WIDTH or fh > image_mod.ART_HEIGHT)
                return self.error_at(size_at, "image '{s}' has frames of {d}x{d}; a frame is 1 to {d} wide and 1 to {d} tall (D-152, D-308)", .{ src.name, fw, fh, image_mod.MAX_ROOM_WIDTH, image_mod.ART_HEIGHT });
            if (width % fw != 0 or height % fh != 0)
                return self.error_at(size_at, "image '{s}' is {d}x{d}, which frames of {d}x{d} do not tile", .{ src.name, width, height, fw, fh });
            const pixels = if (decoded) |d| d.pixels else try self.allocator.alloc(image_mod.Pixel, width * height);
            if (decoded == null) for (src.rows, 0..) |row, y| {
                if (row.slice.len != first.slice.len)
                    return self.error_at(row, "image '{s}' row {d} is {d} characters wide; its first row is {d}", .{ src.name, y + 1, row.slice.len, first.slice.len });
                for (0..width) |x| {
                    const code = row.slice[x * code_width ..][0..code_width];
                    const index = for (self.palette_src.items, 0..) |entry, i| {
                        if (std.mem.eql(u8, entry.code.slice, code)) break i;
                    } else return self.error_at(row, "image '{s}' row {d} uses code \"{s}\", which the palette does not declare", .{ src.name, y + 1, code });
                    pixels[y * width + x] = if (index == 0) image_mod.TRANSPARENT else image_mod.Pixel.opaque_colour(palette.items[index]);
                }
            };
            try images.append(.{
                .name = src.name,
                .width = @intCast(width),
                .height = @intCast(height),
                .frame_width = @intCast(fw),
                .frame_height = @intCast(fh),
                .pixels = pixels,
            });
        }
        if (images.items.len > image_mod.MAX_IMAGES) return self.error_at(self.image_srcs.items[image_mod.MAX_IMAGES].at, "a game has at most {d} images", .{image_mod.MAX_IMAGES});

        var backdrops = std.array_list.Managed(BackdropBinding).init(self.allocator);
        for (ast.scene_defs.items) |scene| {
            const tok = scene.backdrop orelse continue;
            const index = try self.image_index(tok, "scene", scene.name);
            const image = images.items[index];
            if (image.width < image_mod.ART_WIDTH or image.width > image_mod.MAX_ROOM_WIDTH or image.height != image_mod.ART_HEIGHT or image.frame_count() != 1)
                return self.error_at(tok, "backdrop '{s}' of scene '{s}' is {d}x{d}; a backdrop is one frame {d} high and {d} to {d} wide (D-152, D-308)", .{ tok.slice, scene.name, image.width, image.height, image_mod.ART_HEIGHT, image_mod.ART_WIDTH, image_mod.MAX_ROOM_WIDTH });
            try backdrops.append(.{ .scene = scene.name, .image = index });
        }

        // Looks first, so a sprite may name one (P48-11, D-181).
        var looks = std.array_list.Managed(LookBinding).init(self.allocator);
        for (self.look_srcs.items) |src| {
            image_mod.validate_name(src.name) catch return self.error_at(src.at, "look name '{s}' is 1 to {d} printable characters", .{ src.name, image_mod.MAX_NAME });
            for (self.image_srcs.items) |img| {
                if (std.mem.eql(u8, img.name, src.name)) return self.error_at(src.at, "look '{s}' has the name of an image; give it its own", .{src.name});
            }
            const index = try self.image_index(src.image, "look", src.name);
            try looks.append(.{ .name = src.name, .image = index, .animations = try self.resolve_steps(src.animations, images.items[index].frame_count(), src.image.slice), .mirror = src.mirror });
        }

        var sprites = std.array_list.Managed(SpriteBinding).init(self.allocator);
        for (self.sprite_srcs.items) |src| {
            const on_stage = for (ast.cast.items) |name| {
                if (std.mem.eql(u8, name, src.target)) break true;
            } else for (ast.props.items) |name| {
                if (std.mem.eql(u8, name, src.target)) break true;
            } else for (self.part_srcs.items) |part| {
                if (std.mem.eql(u8, part.part, src.target)) break true;
            } else false;
            if (!on_stage) {
                var hints = Suggestions{};
                for (ast.cast.items) |name| hints.consider(src.target, name);
                for (ast.props.items) |name| hints.consider(src.target, name);
                self.suggestion = hints.result();
                return self.error_at(src.at, "sprite '{s}' is for a person or prop no scene declares in 'cast:' or 'props:', and no 'part' line names it", .{src.target});
            }
            // A sprite may show a look, which brings its image and animations.
            const named_look = for (looks.items) |look| {
                if (std.mem.eql(u8, look.name, src.image.slice)) break look;
            } else null;
            if (named_look) |look| {
                for (src.animations) |steps| {
                    if (steps.len > 0) return self.error_at(steps[0].at, "sprite '{s}' shows look '{s}', which has its own animations; move these lines to the look", .{ src.target, look.name });
                }
                try sprites.append(.{ .target = src.target, .image = look.image, .animations = look.animations, .mirror = look.mirror });
                continue;
            }
            const index = try self.image_index(src.image, "sprite", src.target);
            try sprites.append(.{ .target = src.target, .image = index, .animations = try self.resolve_steps(src.animations, images.items[index].frame_count(), src.image.slice), .mirror = src.mirror });
        }
        for (self.part_srcs.items) |part| {
            const host_on_stage = for (ast.cast.items) |name| {
                if (std.mem.eql(u8, name, part.host)) break true;
            } else for (ast.props.items) |name| {
                if (std.mem.eql(u8, name, part.host)) break true;
            } else false;
            if (!host_on_stage) return self.error_at(part.at, "part '{s}' is attached to '{s}', which no scene declares in 'cast:' or 'props:'", .{ part.part, part.host });
        }
        for (self.area_srcs.items) |a| {
            const is_prop = for (ast.props.items) |name| {
                if (std.mem.eql(u8, name, a.target)) break true;
            } else false;
            if (!is_prop) {
                var hints = Suggestions{};
                for (ast.props.items) |name| hints.consider(a.target, name);
                self.suggestion = hints.result();
                return self.error_at(a.at, "area '{s}' is for a prop no scene declares in 'props:'", .{a.target});
            }
        }
        var cycles = std.array_list.Managed(image_mod.ColourCycle).init(self.allocator);
        if (self.cycle_srcs.items.len > 0) {
            if (self.palette_src.items.len == 0)
                return self.error_at(self.cycle_srcs.items[0].at, "a colour cycle needs a 'palette:' declaration", .{});
            if (self.cycle_srcs.items.len > image_mod.MAX_CYCLES)
                return self.error_at(self.cycle_srcs.items[image_mod.MAX_CYCLES].at, "a game has at most {d} colour cycles", .{image_mod.MAX_CYCLES});
            var total_cycled: usize = 0;
            for (self.cycle_srcs.items) |src| {
                if (src.codes.len < 2)
                    return self.error_at(src.at, "a colour cycle needs at least two palette codes", .{});
                if (src.codes.len >= image_mod.MAX_COLOURS)
                    return self.error_at(src.at, "a colour cycle has at most {d} colours", .{image_mod.MAX_COLOURS - 1});
                if (src.every == 0 or src.every > image_mod.MAX_DURATION)
                    return self.error_at(src.every_at orelse src.at, "a colour cycle's 'every' interval is {d}; use 1 to {d} display frames", .{ src.every, image_mod.MAX_DURATION });
                total_cycled += src.codes.len;
                if (total_cycled >= image_mod.MAX_COLOURS)
                    return self.error_at(src.at, "colour cycles together hold at most {d} colours", .{image_mod.MAX_COLOURS - 1});
                const own = try self.allocator.alloc(image_mod.Colour, src.codes.len);
                for (src.codes, own, 0..) |code_tok, *dst, j| {
                    const index = for (self.palette_src.items, 0..) |entry, pi| {
                        if (std.mem.eql(u8, entry.code.slice, code_tok.slice)) break pi;
                    } else return self.error_at(code_tok, "colour cycle uses code \"{s}\", which the palette does not declare", .{code_tok.slice});
                    if (index == 0)
                        return self.error_at(code_tok, "palette code \"{s}\" is transparent and cannot be cycled", .{code_tok.slice});
                    const c = palette.items[index];
                    for (own[0..j]) |prior| {
                        if (std.meta.eql(prior, c))
                            return self.error_at(code_tok, "colour cycle repeats colour {d} {d} {d} (\"{s}\"); each cycled colour may belong to one cycle once", .{ c.r, c.g, c.b, code_tok.slice });
                    }
                    for (cycles.items) |other| {
                        for (other.colours) |prior| {
                            if (std.meta.eql(prior, c))
                                return self.error_at(code_tok, "colour cycle repeats colour {d} {d} {d} (\"{s}\"); each cycled colour may belong to one cycle once", .{ c.r, c.g, c.b, code_tok.slice });
                        }
                    }
                    dst.* = c;
                }
                try cycles.append(.{ .colours = own, .every = @intCast(src.every) });
            }
        }

        const effects = try self.resolve_palette_effects(palette.items);
        const codes = try self.allocator.alloc([]const u8, self.palette_src.items.len);
        for (self.palette_src.items, codes) |entry, *code| code.* = entry.code.slice;
        ast.art = .{
            .shades = effects.shades,
            .palettes = effects.palettes,
            .fade = effects.fade,
            .palette_codes = codes,
            .palette = try palette.toOwnedSlice(self.allocator),
            .images = try images.toOwnedSlice(),
            .backdrops = try backdrops.toOwnedSlice(),
            .sprites = try sprites.toOwnedSlice(),
            .areas = self.area_srcs.items,
            .looks = try looks.toOwnedSlice(),
            .parts = self.part_srcs.items,
            .cycles = try cycles.toOwnedSlice(),
        };
    }

    /// Animation lines checked against the image's frames and turned into steps.
    fn resolve_steps(self: *Parser, animations: [image_mod.ANIM_COUNT][]const StepSource, frames: u32, image_name: []const u8) ![image_mod.ANIM_COUNT][]const image_mod.Step {
        var out: [image_mod.ANIM_COUNT][]const image_mod.Step = undefined;
        for (animations, &out) |steps, *slot| {
            const own = try self.allocator.alloc(image_mod.Step, steps.len);
            for (steps, own) |step, *o| {
                if (step.frame >= frames)
                    return self.error_at(step.at, "image '{s}' has {d} frame(s), numbered from 0; frame {d} does not exist", .{ image_name, frames, step.frame });
                if (step.frame > std.math.maxInt(u16))
                    return self.error_at(step.at, "animation frame {d} exceeds {d}", .{ step.frame, std.math.maxInt(u16) });
                if (step.duration > std.math.maxInt(u16))
                    return self.error_at(step.at, "animation step duration {d} exceeds {d} ticks", .{ step.duration, std.math.maxInt(u16) });
                o.* = .{ .frame = @intCast(step.frame), .duration = @intCast(step.duration) };
            }
            slot.* = own;
        }
        return out;
    }

    fn finish_red_lines(self: *Parser) !RedLinesDecl {
        const actor = try self.parse_name();
        if (self.current.tag != .colon) return self.set_error("red lines for '{s}' expect ':' and the options it never takes", .{actor});
        const line = self.current.line;
        try self.advance();
        var options = std.array_list.Managed([]const u8).init(self.allocator);
        while (self.current.line == line and (self.current.tag == .identifier or self.current.tag == .string_literal)) {
            try options.append(try self.parse_name());
            if (self.current.tag != .comma) break;
            try self.advance();
        }
        if (options.items.len == 0) return self.set_error("red lines for '{s}' name no option", .{actor});
        if (self.current.line == line and self.current.tag != .newline and self.current.tag != .eof)
            return self.set_error("red lines for '{s}' expect option names separated by commas", .{actor});
        return .{ .actor = actor, .options = try options.toOwnedSlice() };
    }

    /// Parses `axis <Virtue> between <Pole> and <Pole>` (P45-01). A pole may be quoted or run
    /// to the end of its phrase, so `Condoning Harm` needs no quotes.
    fn parse_axis_decl(self: *Parser) !AxisDecl {
        const axis_line: u32 = @intCast(self.current.line);
        var end_line = axis_line;
        try self.advance(); // axis
        const name = (try self.expect(.identifier)).slice;
        const between = try self.expect(.identifier);
        if (!std.mem.eql(u8, between.slice, "between"))
            return self.set_error("axis '{s}' expects 'between <Pole> and <Pole>'", .{name});
        const first = try self.parse_name();
        if (self.current.tag != .kw_and)
            return self.set_error("axis '{s}' expects 'and' between its two poles", .{name});
        try self.advance();
        const second = try self.parse_name();
        if (std.mem.eql(u8, first, second))
            return self.set_error("axis '{s}' names '{s}' as both poles", .{ name, first });
        for ([_][]const u8{ first, second }) |pole| {
            if (std.mem.eql(u8, pole, name))
                return self.set_error("axis '{s}' names its virtue as a pole", .{name});
        }
        var drift_step: ?u8 = null;
        if (self.current.tag == .indent) {
            try self.advance();
            while (self.current.tag != .dedent and self.current.tag != .eof) {
                const line = self.current;
                end_line = @max(end_line, @as(u32, @intCast(line.line)));
                if (!(line.tag == .identifier and std.mem.eql(u8, line.slice, "drift"))) return self.error_at(line, "axis '{s}' takes only 'drift step <N>' below it", .{name});
                try self.advance();
                if (!(self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "step"))) return self.error_at(self.current, "axis '{s}' expects 'drift step <N>'", .{name});
                try self.advance();
                if (drift_step != null) return self.error_at(line, "axis '{s}' declares its drift step twice", .{name});
                const number = self.current;
                const n = try self.take_u32();
                if (n == 0 or n > value_mod.MAX_DRIFT_STEP) return self.error_at(number, "axis '{s}' drift step is {d}; use 1 to {d} points a step", .{ name, n, value_mod.MAX_DRIFT_STEP });
                drift_step = @intCast(n);
            }
            _ = try self.expect(.dedent);
        }
        return .{ .name = name, .poles = .{ first, second }, .drift_step = drift_step, .line = axis_line, .end_line = end_line };
    }

    fn decision_clause(self: *Parser, owner_kind: []const u8, owner: []const u8) !FactPattern {
        const pattern = try self.parse_fact_pattern();
        if (pattern.args.len == 0 or pattern.args.len > 2)
            return self.set_error("{s} '{s}' line '{s}' needs one or two arguments", .{ owner_kind, owner, pattern.relation });
        return pattern;
    }

    fn rate_index(names: []const []const u8, directive: []const u8) ?usize {
        for (names, 0..) |n, i| if (std.mem.eql(u8, n, directive)) return i;
        return null;
    }

    fn parse_echo_payload(self: *Parser, start: Token) !Stmt {
        if (self.current.line == start.line and self.current.tag == .lparen) {
            try self.advance();
            var notes: Notes = undefined;
            var count: usize = 0;
            while (self.current.tag != .rparen and self.current.tag != .eof) {
                if (count == notes.len) {
                    return self.set_error("echo has more than {d} notes", .{notes.len});
                }
                const tok = try self.expect(.identifier);
                notes[count] = Note.from_name(tok.slice) orelse {
                    return self.set_error("unknown note '{s}' in echo; expected one of C D E F G A B C5", .{tok.slice});
                };
                count += 1;
                if (self.current.tag == .comma) try self.advance();
            }
            if (count != notes.len) {
                return self.set_error("echo has {d} notes; expected {d}", .{ count, notes.len });
            }
            _ = try self.expect(.rparen);
            return .{ .echo_notes = notes };
        }
        if (self.current.line != start.line or self.current.tag != .identifier) {
            return self.error_at(start, "echo expects a declared draft or four notes, such as 'echo Ascend' or 'echo(C, E, G, C5)'", .{});
        }
        const first_tok = try self.expect(.identifier);
        if (self.current.line == start.line and self.current.tag == .comma) {
            var notes: Notes = undefined;
            notes[0] = Note.from_name(first_tok.slice) orelse {
                return self.set_error("unknown note '{s}' in echo; expected one of C D E F G A B C5", .{first_tok.slice});
            };
            var count: usize = 1;
            while (self.current.line == start.line and self.current.tag == .comma) {
                try self.advance();
                if (self.current.line != start.line or self.current.tag != .identifier) {
                    return self.error_at(start, "echo expects four notes on one line, such as 'echo C, E, G, C5'", .{});
                }
                if (count == notes.len) {
                    return self.set_error("echo has more than {d} notes", .{notes.len});
                }
                const tok = try self.expect(.identifier);
                notes[count] = Note.from_name(tok.slice) orelse {
                    return self.set_error("unknown note '{s}' in echo; expected one of C D E F G A B C5", .{tok.slice});
                };
                count += 1;
            }
            if (count != notes.len) {
                return self.set_error("echo has {d} notes; expected {d}", .{ count, notes.len });
            }
            return .{ .echo_notes = notes };
        }
        try self.weave_refs.append(.{
            .kind = .echo,
            .draft = first_tok.slice,
            .line = first_tok.opening_line(),
            .column = first_tok.col,
        });
        return .{ .echo_draft = first_tok.slice };
    }

    /// Parses `draft <Name>(n1, n2, n3, n4) [reverse <Inverse>]` or a constrained seeded
    /// declaration `draft <Name> random [palindrome] [up to <Note>] [needs <Note>...] [reverse <Inverse>]`
    /// and rejects ambiguous note sequences or incompatible rules (D-029, D-329).
    fn parse_draft_decl(self: *Parser, prior: []const DraftDecl) !DraftDecl {
        const draft_tok = self.current;
        try self.advance(); // consume 'draft'
        const name = (try self.expect(.identifier)).slice;
        const start_line = draft_tok.line;

        if (self.current.line == start_line and self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "random")) {
            try self.advance();
            var is_palindrome = false;
            var has_up_to = false;
            var max_note: Note = .B;
            var required_mask: u8 = 0;
            var reverse_name: ?[]const u8 = null;

            while (self.current.line == start_line and self.current.tag == .identifier) {
                const kw = self.current.slice;
                if (std.mem.eql(u8, kw, "palindrome")) {
                    if (is_palindrome) return self.set_error("draft '{s}' declares 'palindrome' twice", .{name});
                    is_palindrome = true;
                    try self.advance();
                } else if (std.mem.eql(u8, kw, "up")) {
                    if (has_up_to) return self.set_error("draft '{s}' declares 'up to' twice", .{name});
                    try self.advance();
                    if (self.current.line != start_line or self.current.tag != .kw_to) {
                        return self.set_error("draft '{s}' expects 'up to <Note>', such as 'up to G'", .{name});
                    }
                    try self.advance();
                    if (self.current.line != start_line or self.current.tag != .identifier) {
                        return self.set_error("draft '{s}' expects a note after 'up to'", .{name});
                    }
                    const n_tok = try self.expect(.identifier);
                    max_note = Note.from_name(n_tok.slice) orelse {
                        return self.set_error("unknown note '{s}' in draft '{s}'; expected one of C D E F G A B C5", .{ n_tok.slice, name });
                    };
                    has_up_to = true;
                } else if (std.mem.eql(u8, kw, "needs")) {
                    try self.advance();
                    while (true) {
                        if (self.current.line != start_line or self.current.tag != .identifier) {
                            return self.set_error("draft '{s}' expects a note after 'needs', such as 'needs G'", .{name});
                        }
                        const n_tok = try self.expect(.identifier);
                        const note = Note.from_name(n_tok.slice) orelse {
                            return self.set_error("unknown note '{s}' in draft '{s}'; expected one of C D E F G A B C5", .{ n_tok.slice, name });
                        };
                        required_mask |= (@as(u8, 1) << @intCast(@intFromEnum(note)));
                        if (self.current.line == start_line and self.current.tag == .comma) {
                            try self.advance();
                        } else break;
                    }
                } else if (std.mem.eql(u8, kw, "reverse")) {
                    if (reverse_name != null) return self.set_error("draft '{s}' declares 'reverse' twice", .{name});
                    try self.advance();
                    if (self.current.line != start_line or self.current.tag != .identifier) {
                        return self.set_error("draft '{s}' expects a name after 'reverse'", .{name});
                    }
                    reverse_name = (try self.expect(.identifier)).slice;
                } else {
                    return self.set_error("unknown option '{s}' in draft '{s}'", .{ kw, name });
                }
            }
            if (self.current.line == start_line and self.current.tag != .eof) {
                return self.set_error("unexpected token '{s}' in draft '{s}'", .{ self.current.slice, name });
            }

            if (!has_up_to and (required_mask & (@as(u8, 1) << @intFromEnum(Note.C5))) != 0) {
                max_note = .C5;
            }
            if (has_up_to) {
                const high_mask: u8 = if (@intFromEnum(max_note) == 7) 0xFF else (@as(u8, 1) << @intCast(@intFromEnum(max_note) + 1)) - 1;
                if ((required_mask & ~high_mask) != 0) {
                    return self.error_at(draft_tok, "draft '{s}' requires a note above its 'up to' limit", .{name});
                }
            }
            if (@intFromEnum(max_note) < 1) {
                return self.error_at(draft_tok, "draft '{s}' needs at least two notes; 'up to C' leaves only one pitch", .{name});
            }
            if (is_palindrome) {
                if (reverse_name) |rn| {
                    return self.error_at(draft_tok, "draft '{s}' is a palindrome; its reverse '{s}' would play the same notes", .{ name, rn });
                }
                if (@popCount(required_mask) > 2) {
                    return self.error_at(draft_tok, "palindrome draft '{s}' can require at most 2 distinct pitches", .{name});
                }
            } else if (@popCount(required_mask) > draft_mod.DRAFT_LEN) {
                return self.error_at(draft_tok, "draft '{s}' requires {d} distinct notes; drafts have {d}", .{ name, @popCount(required_mask), draft_mod.DRAFT_LEN });
            }
            if (reverse_name) |rn| {
                if (std.mem.eql(u8, rn, name)) {
                    return self.error_at(draft_tok, "draft '{s}' cannot be its own reverse", .{name});
                }
            }
            for (prior) |p| {
                const new_names = [_]?[]const u8{ name, reverse_name };
                for (new_names) |maybe_new| {
                    const nn = maybe_new orelse continue;
                    if (std.mem.eql(u8, nn, p.name) or (p.reverse_name != null and std.mem.eql(u8, nn, p.reverse_name.?))) {
                        return self.error_at(draft_tok, "draft name '{s}' is already declared", .{nn});
                    }
                }
            }
            return .{
                .name = name,
                .notes = .{ .C, .C, .C, .C },
                .reverse_name = reverse_name,
                .is_random = true,
                .rule = .{ .palindrome = is_palindrome, .max_note = max_note, .required_mask = required_mask },
                .line = draft_tok.opening_line(),
                .col = draft_tok.col,
            };
        }

        _ = try self.expect(.lparen);
        var notes: Notes = undefined;
        var count: usize = 0;
        while (self.current.tag != .rparen and self.current.tag != .eof) {
            if (count == notes.len) {
                return self.set_error("draft '{s}' has more than {d} notes", .{ name, notes.len });
            }
            const tok = try self.expect(.identifier);
            notes[count] = Note.from_name(tok.slice) orelse {
                return self.set_error("unknown note '{s}' in draft '{s}'; expected one of C D E F G A B C5", .{ tok.slice, name });
            };
            count += 1;
            if (self.current.tag == .comma) try self.advance();
        }
        if (count != notes.len) {
            return self.set_error("draft '{s}' has {d} notes; drafts have exactly {d}", .{ name, count, notes.len });
        }
        _ = try self.expect(.rparen);

        var reverse_name: ?[]const u8 = null;
        if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "reverse")) {
            try self.advance();
            reverse_name = (try self.expect(.identifier)).slice;
        }

        if (reverse_name) |rn| {
            if (std.mem.eql(u8, rn, name)) {
                return self.set_error("draft '{s}' cannot be its own reverse", .{name});
            }
            if (draft_mod.is_palindrome(notes)) {
                return self.set_error("draft '{s}' is a palindrome; its reverse '{s}' would play the same notes", .{ name, rn });
            }
        }

        for (prior) |p| {
            const new_names = [_]?[]const u8{ name, reverse_name };
            for (new_names) |maybe_new| {
                const nn = maybe_new orelse continue;
                if (std.mem.eql(u8, nn, p.name) or (p.reverse_name != null and std.mem.eql(u8, nn, p.reverse_name.?))) {
                    return self.set_error("draft name '{s}' is already declared", .{nn});
                }
            }
            if (!p.is_random) {
                if (draft_mod.notes_eql(notes, p.notes) or draft_mod.notes_eql(notes, draft_mod.reversed(p.notes))) {
                    return self.set_error("draft '{s}' plays the same notes as draft '{s}' (forward or reversed)", .{ name, p.name });
                }
            }
        }

        return .{
            .name = name,
            .notes = notes,
            .reverse_name = reverse_name,
            .line = draft_tok.opening_line(),
            .col = draft_tok.col,
        };
    }

    fn check_draft_pool(self: *Parser, decls: []const DraftDecl) !void {
        var has_random = false;
        var total: usize = 0;
        var last_line: u32 = 1;
        var last_col: u32 = 1;
        for (decls) |d| {
            total += if (d.reverse_name != null) 2 else 1;
            if (d.is_random) {
                has_random = true;
                last_line = d.line;
                last_col = d.col;
            }
        }
        if (!has_random) return;

        const table = try self.allocator.alloc(draft_mod.CompiledDraft, total);
        defer self.allocator.free(table);
        var next_id: u32 = 1;
        var pos: usize = 0;
        for (decls) |d| {
            const ent = @import("../world.zig").EntityId.from_int(next_id);
            next_id += 1;
            const inv: ?@import("../world.zig").EntityId = if (d.reverse_name != null) blk: {
                const e = @import("../world.zig").EntityId.from_int(next_id);
                next_id += 1;
                break :blk e;
            } else null;
            table[pos] = .{
                .entity = ent,
                .notes = d.notes,
                .inverse = inv,
                .kind = if (d.is_random) .random else .fixed,
                .rule = d.rule,
            };
            pos += 1;
            if (inv) |ie| {
                table[pos] = .{
                    .entity = ie,
                    .notes = draft_mod.reversed(d.notes),
                    .inverse = ent,
                    .kind = if (d.is_random) .random_reverse else .fixed,
                };
                pos += 1;
            }
        }

        draft_mod.validate_pool(table) catch |err| {
            const msg = switch (err) {
                error.TooManyRandomDrafts => "too many random drafts declared",
                else => "random draft constraints cannot be satisfied without colliding with existing drafts",
            };
            self.diagnostic = .{ .line = last_line, .column = last_col, .message = msg };
            return error.UnexpectedToken;
        };
    }

    fn draft_declared(drafts: []const DraftDecl, name: []const u8) bool {
        for (drafts) |d| {
            if (std.mem.eql(u8, d.name, name)) return true;
            if (d.reverse_name) |rn| if (std.mem.eql(u8, rn, name)) return true;
        }
        return false;
    }

    fn parse_routine_decl(self: *Parser) !Routine {
        try self.advance(); // consume 'routine'
        const name_line = self.current.line;
        const name_column = self.current.col;
        const name = try self.parse_name();
        // `routine Name:` with no actor belongs to the Scene (D-271), which runs it as it runs
        // `routine Name(Scene):` (D-094).
        var entity: []const u8 = "Scene";
        if (self.current.tag == .lparen) {
            try self.advance();
            entity = try self.parse_name();
            _ = try self.expect(.rparen);
        }
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);

        const body = try self.parse_stmt_list();
        _ = try self.expect(.dedent);

        return .{
            .name = name,
            .entity = entity,
            .body = body,
            .line = name_line,
            .column = name_column,
        };
    }

    /// A path block may assert facts and declare the routines that belong to that route.
    /// Facts run when the path is selected; routines are guarded by the active path at runtime.
    fn parse_path_decl(self: *Parser) !PathDecl {
        try self.advance(); // consume 'path'
        const name = (try self.expect(.identifier)).slice;
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);

        var facts = std.array_list.Managed(Stmt).init(self.allocator);
        var routines = std.array_list.Managed(Routine).init(self.allocator);
        while (self.current.tag != .dedent and self.current.tag != .eof) {
            switch (self.current.tag) {
                .kw_remember => try facts.append(try self.parse_remember_stmt()),
                .kw_now => try facts.append(try self.parse_now_stmt()),
                .kw_forget => {
                    try self.advance();
                    const pat = try self.parse_fact_pattern();
                    try facts.append(.{ .forget = .{
                        .relation = pat.relation,
                        .args = pat.args,
                    } });
                },
                .kw_routine => try routines.append(try self.parse_routine_decl()),
                else => return self.set_error("expected a fact statement or routine in path block, found {s} ('{s}')", .{
                    @tagName(self.current.tag),
                    self.current.slice,
                }),
            }
        }
        _ = try self.expect(.dedent);

        return .{
            .name = name,
            .facts = try facts.toOwnedSlice(),
            .routines = try routines.toOwnedSlice(),
        };
    }

    fn parse_stmt_list(self: *Parser) ![]const Stmt {
        if (self.stmt_depth >= MAX_STMT_DEPTH) return error.NestingTooDeep;
        self.stmt_depth += 1;
        defer self.stmt_depth -= 1;

        var list = std.array_list.Managed(Stmt).init(self.allocator);

        while (self.current.tag != .dedent and self.current.tag != .eof) {
            switch (self.current.tag) {
                .kw_remember => {
                    try list.append(try self.parse_remember_stmt());
                },
                .kw_forget => try list.append(try self.parse_forget_stmt()),
                .kw_now => {
                    try list.append(try self.parse_now_stmt());
                },
                .kw_roll => try list.append(try self.parse_roll_into()),
                .kw_transition => {
                    const transition_line: u32 = @intCast(self.current.line);
                    const transition_col: u32 = @intCast(self.current.col);
                    try self.advance(); // consume 'transition'
                    _ = try self.expect(.kw_to);
                    _ = try self.expect(.kw_scene);
                    _ = try self.old_scene_colon(OLD_TRANSITION_COLON);
                    const target_scene = try self.parse_name();
                    try list.append(.{ .transition_scene = .{ .target_scene = target_scene, .mark = try self.transition_mark(), .line = transition_line, .col = transition_col } });
                },
                .kw_choice => {
                    var choices = std.array_list.Managed(DialogueChoice).init(self.allocator);
                    while (self.current.tag == .kw_choice) {
                        const choice_line: u32 = @intCast(self.current.line);
                        try self.advance(); // consume 'choice'
                        const text = if (self.current.tag == .string_literal)
                            (try self.expect(.string_literal)).slice
                        else
                            try self.parse_name();
                        var guard: ?Expr = null;
                        if (self.current.tag == .kw_if) {
                            try self.advance();
                            guard = try self.parse_expr();
                        }
                        var where_patterns = std.array_list.Managed(FactPattern).init(self.allocator);
                        if (self.current.tag == .kw_where) {
                            try self.advance();
                            try self.parse_where_clauses(&where_patterns, false);
                        }
                        const window = try self.parse_choice_window(choice_line);
                        _ = try self.expect(.colon);
                        _ = try self.expect(.indent);
                        const body = try self.parse_stmt_list();
                        _ = try self.expect(.dedent);
                        try choices.append(.{
                            .text = text,
                            .guard = guard,
                            .where_patterns = try where_patterns.toOwnedSlice(),
                            .from = window.from,
                            .take = window.take,
                            .body = body,
                            .line = choice_line,
                        });
                    }
                    try list.append(.{ .choice_block = try choices.toOwnedSlice() });
                },
                .kw_walk => {
                    const walk_line: u32 = @intCast(self.current.line);
                    const walk_col: u32 = @intCast(self.current.col);
                    try self.advance();
                    const ent = try self.take_walker_name();
                    if (self.current.tag == .identifier and self.current.line == walk_line and std.mem.eql(u8, self.current.slice, "through")) {
                        try self.advance();
                        if (self.current.line != walk_line) return self.set_error("'walk ... through' names a door, such as walk Hero through FrontDoor", .{});
                        const door = try self.parse_name();
                        var then: ?[]const u8 = null;
                        if (self.current.tag == .kw_to and self.current.line == walk_line) {
                            try self.advance();
                            then = try self.parse_name();
                        }
                        try list.append(.{ .walk_through = .{ .entity = ent, .door = door, .then = then, .line = walk_line, .col = walk_col } });
                        continue;
                    }
                    _ = try self.expect(.kw_to);
                    const target = try self.parse_name();
                    try list.append(.{ .walk = .{ .entity = ent, .target = target, .mark = try self.transition_mark(), .line = walk_line, .col = walk_col } });
                },
                .kw_face => {
                    try self.advance();
                    const ent = try self.parse_name();
                    _ = try self.expect(.kw_toward);
                    const target = try self.parse_name();
                    try list.append(.{ .face = .{ .entity = ent, .target = target } });
                },
                .kw_wait => try list.append(try self.parse_wait_stmt()),
                .kw_loop => {
                    try self.advance();
                    _ = try self.expect(.colon);
                    _ = try self.expect(.indent);
                    const loop_body = try self.parse_stmt_list();
                    _ = try self.expect(.dedent);
                    try list.append(.{ .loop_stmt = loop_body });
                },
                .kw_if => try list.append(try self.parse_if_stmt()),
                .kw_interrupt => {
                    try self.advance();
                    const ent = try self.parse_name();
                    _ = try self.expect(.kw_with);
                    _ = try self.expect(.colon);
                    _ = try self.expect(.indent);
                    const int_body = try self.parse_stmt_list();
                    _ = try self.expect(.dedent);
                    try list.append(.{ .interrupt_with = .{ .entity = ent, .body = int_body } });
                },
                .kw_say => {
                    const say_line: u32 = @intCast(self.current.line);
                    const say_at = self.current;
                    try self.advance(); // consume 'say' (P7-04, D-009)
                    const speaker = try self.parse_name();
                    const staged = std.mem.eql(u8, speaker, STAGE_SPEAKER);
                    if (staged) try self.removed(say_at, OLD_SAY_SCENE);
                    if (self.current.tag == .kw_to) {
                        try self.advance();
                        _ = try self.parse_name();
                    }
                    const colon = self.lexer.pos;
                    _ = try self.expect(.colon);
                    if (staged) try self.old_say_scene(say_at, colon);
                    const quoted = self.current.tag == .string_literal;
                    const words_at = self.current;
                    const text = if (quoted)
                        (try self.expect(.string_literal)).slice
                    else if (self.current.tag == .lparen) blk: {
                        try self.advance();
                        var paren_buf = std.array_list.Managed(u8).init(self.allocator);
                        while (self.current.tag != .rparen and self.current.tag != .eof) {
                            if (paren_buf.items.len > 0) try paren_buf.append(' ');
                            try paren_buf.appendSlice(self.current.slice);
                            try self.advance();
                        }
                        if (self.current.tag == .rparen) try self.advance();
                        break :blk try paren_buf.toOwnedSlice();
                    } else (try self.parse_name());
                    if (staged and !quoted) try self.quote_words(self.offset_of(words_at), self.last_end, text);
                    try list.append(.{ .say = .{ .speaker = speaker, .text = text, .line = say_line } });
                },
                .kw_animate => try list.append(try self.parse_animate_stmt()),
                .kw_play => try list.append(try self.parse_music_stmt()),
                .kw_stop => {
                    const stop_line = self.current.line;
                    try self.advance();
                    // A bare `stop` ends what is running (D-271); the other forms name what to stop.
                    if (self.current.line != stop_line or self.current.tag == .newline or self.current.tag == .dedent or self.current.tag == .eof) {
                        try list.append(.{ .stop_routine = {} });
                        continue;
                    }
                    // `stop watching` (D-228).
                    if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "watching")) {
                        try self.advance();
                        try list.append(.{ .watch_scene = null });
                        continue;
                    }
                    if (self.current.tag == .kw_score) {
                        try self.advance();
                        try list.append(.{ .play_score = null });
                        continue;
                    }
                    // `stop <Actor>` ends the actor's mover (D-278).
                    if (self.current.tag == .identifier or self.current.tag == .string_literal) {
                        const at = self.current;
                        const who = try self.parse_name();
                        try list.append(.{ .mover = .{ .kind = .stop, .entity = who, .line = @intCast(at.line), .col = @intCast(at.col) } });
                        continue;
                    }
                    const anim_line: u32 = @intCast(self.current.line);
                    _ = try self.expect(.kw_animate);
                    const clip = try self.parse_name();
                    try list.append(.{ .animate = .{ .target = "Scene", .clip = clip, .is_stop = true, .line = anim_line } });
                },
                .kw_resume => {
                    const resume_at = self.current;
                    try self.removed(resume_at, "BeSpoke 2.0 removed 'resume'; write 'done'");
                    try self.advance();
                    var described = self.last_end;
                    while (self.current.tag == .identifier) {
                        const here = self.current.line == resume_at.line;
                        _ = try self.parse_name();
                        if (here) described = self.last_end;
                    }
                    try self.edit(self.offset_of(resume_at), described, "done", true);
                    try list.append(.{ .resume_stmt = {} });
                },
                .kw_done => {
                    try self.advance();
                    try list.append(.{ .resume_stmt = {} });
                },
                .kw_duel => {
                    // `duel <Player> with <Foe>` (D-226).
                    const start = self.current;
                    try self.advance();
                    const player = try self.parse_name();
                    try self.take_word("with");
                    const foe = try self.parse_name();
                    const line: u32 = @intCast(start.line);
                    const col: u32 = @intCast(start.col);
                    try self.run_refs.append(self.allocator, .{ .kind = .duel, .name = foe, .line = line, .column = col });
                    try list.append(.{ .start_duel = .{ .player = player, .foe = foe, .line = line, .col = col } });
                },
                .kw_weave => {
                    try self.advance(); // consume 'weave'
                    const draft_tok = self.current;
                    const draft_name = try self.parse_name();
                    _ = try self.expect(.kw_on);
                    const target = try self.parse_name();
                    try self.weave_refs.append(.{ .draft = draft_name, .line = draft_tok.opening_line(), .column = draft_tok.col });
                    try list.append(.{ .weave = .{ .draft = draft_name, .target = target } });
                },
                .identifier => {
                    const start = self.current;
                    if (try self.take_talk(start)) |talk| {
                        try list.append(talk);
                        continue;
                    }
                    if (try self.take_adjust(start)) |stmt| {
                        try list.append(stmt);
                        continue;
                    }
                    if (try self.take_ask(start)) |stmt| {
                        try list.append(stmt);
                        continue;
                    }
                    if (try self.take_pick(start)) |stmt| {
                        try list.append(stmt);
                        continue;
                    }
                    if (std.mem.eql(u8, start.slice, "echo")) {
                        try self.advance();
                        if (self.current.tag == .kw_is or self.current.tag == .kw_are) {
                            try self.advance();
                            try list.append(try self.finish_state_stmt(start.slice));
                            continue;
                        }
                        try list.append(try self.parse_echo_payload(start));
                        continue;
                    }
                    if (std.mem.eql(u8, start.slice, "pour")) {
                        try self.advance();
                        if (self.current.tag == .kw_is or self.current.tag == .kw_are) {
                            try self.advance();
                            try list.append(try self.finish_state_stmt(start.slice));
                            continue;
                        }
                        const source = if (self.current.tag == .string_literal)
                            (try self.expect(.string_literal)).slice
                        else
                            (try self.expect(.identifier)).slice;
                        try self.take_word("into");
                        const target = try self.parse_name();
                        try list.append(.{ .pour = .{ .source = source, .target = target } });
                        continue;
                    }
                    // `open branch <Name>` and `place <Thing> at <Scene> <Mark>` (D-235).
                    if (std.mem.eql(u8, start.slice, "open")) {
                        try self.advance();
                        if (try self.take_open_branch(start)) |stmt| {
                            try list.append(stmt);
                            continue;
                        }
                        return self.error_at(start, "'open' starts 'open branch <Name>'", .{});
                    }
                    if (try self.take_place(start)) |stmt| {
                        try list.append(stmt);
                        continue;
                    }
                    // `watch <Scene>` (D-228), a word like `fire`.
                    if (std.mem.eql(u8, start.slice, "watch") and self.current.line == start.line) {
                        try self.advance();
                        if (self.current.tag == .kw_is or self.current.tag == .kw_are) {
                            try self.advance();
                            try list.append(try self.finish_state_stmt(start.slice));
                            continue;
                        }
                        if ((self.current.tag != .identifier and self.current.tag != .string_literal) or self.current.line != start.line)
                            return self.error_at(start, "watch expects a scene, such as 'watch Kitchen'", .{});
                        const scene = try self.parse_name();
                        try self.run_refs.append(self.allocator, .{ .kind = .scene, .name = scene, .line = @intCast(start.line), .column = @intCast(start.col) });
                        try list.append(.{ .watch_scene = scene });
                        continue;
                    }
                    // `choose path <Name>` and `start <Routine>` (D-225), words like `fire`.
                    if (std.mem.eql(u8, start.slice, "choose") or std.mem.eql(u8, start.slice, "start")) {
                        const choosing = start.slice[0] == 'c';
                        try self.advance();
                        if (self.current.tag == .kw_is or self.current.tag == .kw_are) {
                            try self.advance();
                            try list.append(try self.finish_state_stmt(start.slice));
                            continue;
                        }
                        if (choosing) {
                            if (self.current.tag != .kw_path or self.current.line != start.line)
                                return self.error_at(start, "choose expects a path, such as 'choose path Stealth'", .{});
                            try self.advance();
                        }
                        if ((self.current.tag != .identifier and self.current.tag != .string_literal) or self.current.line != start.line)
                            return self.error_at(start, "start expects a routine, such as 'start Patrol'", .{});
                        const name = try self.parse_name();
                        const line: u32 = @intCast(start.line);
                        const col: u32 = @intCast(start.col);
                        try self.run_refs.append(self.allocator, .{ .kind = if (choosing) .path else .routine, .name = name, .line = line, .column = col });
                        if (choosing) {
                            try list.append(.{ .choose_path = .{ .name = name, .line = line, .col = col } });
                        } else {
                            try list.append(.{ .start_routine = .{ .name = name, .line = line, .col = col } });
                        }
                        continue;
                    }
                    // `hands off` / `hands on` (P59-04, D-274) and `game over "text"` (P59-05,
                    // D-275): words, matched with the word after them on the line, so `hands`
                    // and `game` stay usable names.
                    if (std.mem.eql(u8, start.slice, "hands")) if (self.next_word_on_line(start, "off", "on")) |word| {
                        try self.advance();
                        try self.advance();
                        try list.append(.{ .hands = std.mem.eql(u8, word, "off") });
                        continue;
                    };
                    // `wander <Actor>`, `follow <Actor> after <Target>`, `chase <Actor> after
                    // <Target>` (P60-01, D-278): words, matched only with a name after them on
                    // the line, so `wander`, `follow`, and `chase` stay usable names.
                    if (mover_word(start.slice)) |kind| if (self.name_follows_on_line(start)) {
                        try self.advance();
                        // One word or one quoted name: a name may run to several words, and
                        // `after` would read as part of it.
                        const who = self.current.slice;
                        try self.advance();
                        var target: []const u8 = "";
                        if (kind != .wander) {
                            if (self.current.tag != .identifier or !std.mem.eql(u8, self.current.slice, "after") or self.current.line != start.line)
                                return self.error_at(self.current, "'{s} {s}' needs 'after' and who to {s}, such as {s} {s} after Hero", .{ start.slice, who, start.slice, start.slice, who });
                            try self.advance();
                            if (self.current.line != start.line or (self.current.tag != .identifier and self.current.tag != .string_literal))
                                return self.error_at(self.current, "'{s} {s} after' needs who to {s}", .{ start.slice, who, start.slice });
                            target = try self.parse_name();
                        }
                        try list.append(.{ .mover = .{ .kind = kind, .entity = who, .target = target, .line = @intCast(start.line), .col = @intCast(start.col) } });
                        continue;
                    };
                    // Camera orders (P64-02, D-308): `pan` and `camera` are words.
                    if (std.mem.eql(u8, start.slice, "pan") and self.next_word_on_line(start, "camera", "camera") != null) {
                        try self.advance();
                        try self.advance();
                        if (self.current.line != start.line or !std.mem.eql(u8, self.current.slice, "to"))
                            return self.error_at(start, "'pan camera' needs 'to' and a mark, such as pan camera to Bollards over 4 ticks", .{});
                        try self.advance();
                        if (self.current.tag != .identifier or self.current.line != start.line)
                            return self.error_at(start, "'pan camera to' needs a mark", .{});
                        // The mark's words stop at `over`, which a mark's name never holds.
                        const mark = if (self.current.tag == .string_literal) (try self.expect(.string_literal)).slice else blk: {
                            var words = std.array_list.Managed(u8).init(self.allocator);
                            try words.appendSlice((try self.expect(.identifier)).slice);
                            while ((self.current.tag == .identifier or self.current.tag == .number) and self.current.line == start.line and !std.mem.eql(u8, self.current.slice, "over")) {
                                try words.append(' ');
                                try words.appendSlice(self.current.slice);
                                try self.advance();
                            }
                            break :blk try words.toOwnedSlice();
                        };
                        var ticks: u32 = 1;
                        if (self.current.line == start.line and std.mem.eql(u8, self.current.slice, "over")) {
                            try self.advance();
                            ticks = try self.take_u32();
                            if (self.current.line == start.line and (self.current.tag == .kw_ticks or std.mem.eql(u8, self.current.slice, "tick"))) try self.advance();
                            if (ticks == 0 or ticks > camera_mod.MAX_PAN_TICKS)
                                return self.error_at(start, "a camera pan takes 1 to {d} ticks", .{camera_mod.MAX_PAN_TICKS});
                        }
                        try list.append(.{ .camera = .{ .order = .pan, .target = mark, .ticks = ticks } });
                        continue;
                    }
                    // `shake screen for <N> ticks [strength <S>]` (P64-04, D-310): `shake` is a word.
                    if (std.mem.eql(u8, start.slice, "shake") and self.next_word_on_line(start, "screen", "screen") != null) {
                        try list.append(try self.parse_shake_stmt(start));
                        continue;
                    }
                    if (std.mem.eql(u8, start.slice, "camera")) if (self.next_word_on_line(start, "at", "follows")) |word| {
                        try self.advance();
                        try self.advance();
                        if (self.current.tag != .identifier or self.current.line != start.line)
                            return self.error_at(start, "'camera {s}' needs {s}", .{ word, if (std.mem.eql(u8, word, "at")) "a mark" else "who to follow" });
                        const name = try self.parse_name();
                        try list.append(.{ .camera = .{ .order = if (std.mem.eql(u8, word, "at")) .at else .follows, .target = name, .ticks = 0 } });
                        continue;
                    };
                    // `fade music <what> to <N> [over <beats>]` (P63-06, D-305): `fade` is a word.
                    if (std.mem.eql(u8, start.slice, "fade") and self.next_word_on_line(start, "music", "music") != null) {
                        try self.advance();
                        try self.advance();
                        try list.append(.{ .music_fade = try self.parse_music_fade(start) });
                        continue;
                    }
                    if (std.mem.eql(u8, start.slice, "game") and self.next_word_on_line(start, "over", "over") != null) {
                        try self.advance();
                        try self.advance();
                        if (self.current.tag != .string_literal or self.current.line != start.line)
                            return self.error_at(start, "'game over' needs the words that end the game, such as game over \"You have died.\"", .{});
                        const text = (try self.expect(.string_literal)).slice;
                        if (text.len == 0) return self.error_at(start, "'game over' needs words to say", .{});
                        try list.append(.{ .game_over = text });
                        continue;
                    }
                    // `narrate "words"` (P73-05, D-340) is the stage speaking, shown without a
                    // name. `narrate` is a word, as `fire` is.
                    if (try self.take_narrate(start)) |stmt| {
                        try list.append(stmt);
                        continue;
                    }
                    if (try self.take_prompt(start)) |stmt| {
                        try list.append(stmt);
                        continue;
                    }
                    // `show <Thing> as <Look>` and `reset turns` (P73-08, D-346).
                    if (try self.take_setting_stmt(start)) |stmt| {
                        try list.append(stmt);
                        continue;
                    }
                    // `fire <Cue>(...)` (D-223): `fire` is a word, so `fire is lit` still reads
                    // as a state of a thing called fire.
                    // `act <Cue>(...)` (P64-05, D-311): `act` is a word, as `fire` is.
                    if (std.mem.eql(u8, start.slice, "act")) {
                        try self.advance();
                        if (self.current.tag == .identifier and self.current.line == start.line) {
                            try list.append(try self.parse_act_cue_stmt(start));
                            continue;
                        }
                        if (self.current.tag == .kw_is or self.current.tag == .kw_are) {
                            try self.advance();
                            try list.append(try self.finish_state_stmt(start.slice));
                            continue;
                        }
                        return self.error_at(start, "act expects a cue with an actor and a target, such as 'act TalksTo(Hero, Purser)'", .{});
                    }
                    if (std.mem.eql(u8, start.slice, "fire")) {
                        try self.advance();
                        if (self.current.tag == .identifier and self.current.line == start.line) {
                            try list.append(try self.parse_fire_cue_stmt(start));
                            continue;
                        }
                        if (self.current.tag == .kw_is or self.current.tag == .kw_are) {
                            try self.advance();
                            try list.append(try self.finish_state_stmt(start.slice));
                            continue;
                        }
                        return self.error_at(start, "fire expects a cue, such as 'fire Answers(Keeper, Hero)'", .{});
                    }
                    const subj = try self.parse_name();
                    if (self.current.tag == .kw_is or self.current.tag == .kw_are) {
                        try self.advance();
                        const stmt = try self.finish_state_stmt(subj);
                        try list.append(stmt);
                    } else {
                        self.suggest_keyword(start.slice, &.{ .kw_remember, .kw_forget, .kw_now, .kw_transition, .kw_choice, .kw_walk, .kw_face, .kw_wait, .kw_loop, .kw_if, .kw_interrupt, .kw_say, .kw_animate, .kw_play, .kw_stop, .kw_done, .kw_weave });
                        return self.error_at(start, "unexpected statement '{s}'", .{subj});
                    }
                },
                else => {
                    return self.set_error("unexpected statement token {s} ('{s}')", .{
                        @tagName(self.current.tag),
                        self.current.slice,
                    });
                },
            }
        }

        return try list.toOwnedSlice();
    }

    /// `if <condition>:` with an optional `else:` (D-271), or `else if <condition>:` chains
    /// (P73-02, D-336): an `else if` is an `else:` holding one `if`, so it compiles to the
    /// jumps nesting already made. An explicit error set breaks the inferred-set loop with
    /// parse_stmt_list.
    fn parse_if_stmt(self: *Parser) anyerror!Stmt {
        const at = self.current.slice;
        try self.advance();
        const cond = try self.parse_expr();
        _ = try self.expect(.colon);
        _ = try self.expect(.indent);
        const if_body = try self.parse_stmt_list();
        _ = try self.expect(.dedent);
        var else_body: []const Stmt = &.{};
        if (self.current.tag == .kw_else) {
            try self.advance();
            if (self.current.tag == .kw_if) {
                const chained = try self.allocator.alloc(Stmt, 1);
                chained[0] = try self.parse_if_stmt();
                else_body = chained;
            } else {
                _ = try self.expect(.colon);
                _ = try self.expect(.indent);
                else_body = try self.parse_stmt_list();
                _ = try self.expect(.dedent);
            }
        }
        return .{ .if_stmt = .{ .cond = cond, .body = if_body, .else_body = else_body, .at = at } };
    }

    fn parse_wait_stmt(self: *Parser) !Stmt {
        const wait_line: u32 = @intCast(self.current.line);
        try self.advance();
        if (self.current.tag == .number) {
            const num_tok = self.current;
            try self.advance();
            // `wait 3` and `wait 3 ticks` are the same (D-271). A word after the count
            // on its line is still read as `ticks`, so `wait 1 tikcs` keeps its hint.
            if (self.current.tag == .kw_ticks or (self.current.line == num_tok.line and self.current.tag == .identifier)) {
                _ = try self.expect(.kw_ticks);
            }
            const ticks = try self.parse_number(u32, num_tok, "tick count", num_tok.slice);
            return .{ .wait_ticks = .{ .ticks = ticks, .line = wait_line } };
        }
        if (self.current.tag == .kw_until) {
            try self.advance();
            const expr = try self.parse_expr();
            return .{ .wait_until = expr };
        }
        self.suggest_keyword(self.current.slice, &.{.kw_until});
        return self.set_error("expected a tick count or 'until' after 'wait', found '{s}'", .{self.current.slice});
    }

    fn parse_animate_stmt(self: *Parser) !Stmt {
        const anim_line: u32 = @intCast(self.current.line);
        try self.advance();
        if (self.current.tag == .lparen) {
            try self.advance();
            const target = try self.parse_name();
            _ = try self.expect(.comma);
            const clip = try self.parse_name();
            _ = try self.expect(.rparen);
            return .{ .animate = .{ .target = target, .clip = clip, .is_stop = false, .line = anim_line } };
        }
        const clip = try self.parse_name();
        return .{ .animate = .{ .target = "Scene", .clip = clip, .is_stop = false, .line = anim_line } };
    }

    fn parse_shake_stmt(self: *Parser, start: Token) !Stmt {
        const shape = "'shake screen' expects 'shake screen for <N> ticks', then optionally 'strength <S>'";
        try self.advance();
        try self.advance();
        if (self.current.line != start.line or !std.mem.eql(u8, self.current.slice, "for")) return self.error_at(start, shape, .{});
        try self.advance();
        if (self.current.line != start.line or self.current.tag != .number) return self.error_at(start, shape, .{});
        const ticks_at = self.current;
        const ticks = try self.take_u32();
        if (ticks == 0 or ticks > shake_mod.MAX_TICKS)
            return self.error_at(ticks_at, "a screen shake takes 1 to {d} ticks", .{shake_mod.MAX_TICKS});
        if (self.current.line == start.line and (self.current.tag == .kw_ticks or std.mem.eql(u8, self.current.slice, "tick"))) try self.advance();
        var strength: u32 = shake_mod.DEFAULT_STRENGTH;
        if (self.current.line == start.line and std.mem.eql(u8, self.current.slice, "strength")) {
            try self.advance();
            if (self.current.line != start.line or self.current.tag != .number) return self.error_at(start, shape, .{});
            const at = self.current;
            strength = try self.take_u32();
            if (strength == 0 or strength > shake_mod.MAX_STRENGTH)
                return self.error_at(at, "a screen shake's strength is 1 to {d} art pixels", .{shake_mod.MAX_STRENGTH});
        }
        return .{ .shake = .{ .ticks = ticks, .strength = strength, .line = @intCast(start.line) } };
    }

    fn parse_act_cue_stmt(self: *Parser, start: Token) !Stmt {
        const pat = try self.parse_fact_pattern();
        self.fact_uses.items[self.fact_uses.items.len - 1].cue = true;
        if (pat.args.len < 2 or pat.args.len > 3) return self.error_at(start, "act '{s}' takes an actor, a target, and at most one more", .{pat.relation});
        return .{ .act = .{ .cue = pat.relation, .args = pat.args, .line = @intCast(start.line), .col = @intCast(start.col) } };
    }

    fn parse_fire_cue_stmt(self: *Parser, start: Token) !Stmt {
        const pat = try self.parse_fact_pattern();
        self.fact_uses.items[self.fact_uses.items.len - 1].cue = true;
        if (pat.args.len > 3) return self.error_at(start, "fire '{s}' takes an actor and at most two targets", .{pat.relation});
        return .{ .fire = .{ .cue = pat.relation, .args = pat.args, .line = @intCast(start.line), .col = @intCast(start.col) } };
    }

    fn parse_now_stmt(self: *Parser) !Stmt {
        try self.advance(); // consume 'now'
        const target = try self.parse_name();
        if (self.current.tag == .kw_is or self.current.tag == .kw_are) {
            try self.advance();
        }
        return self.finish_state_stmt(target);
    }

    /// A state word after `is` names a relation, so it takes the relation's capital (D-161):
    /// `now Lamp is lit` and `Lit(Lamp)` are one fact. A word already capitalised is unchanged
    /// and keeps pointing into the source; a lowercase one is copied into the parser's arena.
    fn state_word(self: *Parser, word: []const u8) ![]const u8 {
        if (word.len == 0 or !std.ascii.isLower(word[0])) return word;
        const copy = try self.allocator.dupe(u8, word);
        copy[0] = std.ascii.toUpper(copy[0]);
        return copy;
    }

    fn finish_state_stmt(self: *Parser, target: []const u8) !Stmt {
        var is_neg = false;
        if (self.current.tag == .kw_not) {
            try self.old_bang();
            is_neg = true;
            try self.advance();
        }
        const state = try self.state_word(try self.parse_name());
        if (self.current.tag == .kw_with) {
            try self.advance();
        }
        if (self.current.tag == .kw_in) {
            try self.advance();
            if (self.current.tag == .kw_the) try self.advance();
            if (self.current.tag == .identifier or self.current.tag == .kw_scene) _ = try self.advance();
        }
        // A stage direction reads as a sentence, so it may end with a full stop
        // (`Hero is not waiting in the scene.`); the lexer once skipped it, and P74-01 keeps it legal here only.
        if (self.current.tag == .period) try self.advance();
        var args = try self.allocator.alloc([]const u8, 1);
        args[0] = target;
        if (is_neg) {
            return Stmt{
                .forget = .{
                    .relation = state,
                    .args = args,
                },
            };
        } else {
            return Stmt{
                .remember = .{
                    .relation = state,
                    .args = args,
                    .ttl_ticks = 0,
                },
            };
        }
    }

    /// `raise` or `lower` at `start` with a fact pattern after it on the line (P74-07, D-358);
    /// null otherwise, so both words stay usable names.
    fn take_adjust(self: *Parser, start: Token) !?Stmt {
        const lower = std.mem.eql(u8, start.slice, "lower");
        if (!lower and !std.mem.eql(u8, start.slice, "raise")) return null;
        if (!self.name_follows_on_line(start)) return null;
        try self.advance();
        const target = try self.parse_fact_pattern();
        if (!(self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "by")))
            return self.error_at(self.current, "'{s}' needs 'by' and an amount, such as {s} {s}(...) by 5", .{ start.slice, start.slice, target.relation });
        try self.advance();
        const amount = try self.parse_number_term();
        var scale: ?NumberTerm = null;
        var divisor: u32 = 1;
        if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "scaled") and self.current.line == start.line) {
            try self.advance();
            try self.take_word("by");
            // `/` lexes only here; the token after the term is read while the term is parsed.
            self.lexer.allow_slash = true;
            scale = self.parse_number_term() catch |err| {
                self.lexer.allow_slash = false;
                return err;
            };
            self.lexer.allow_slash = false;
            if (self.current.tag != .slash) return self.error_at(self.current, "'scaled by' needs a divisor, such as scaled by Boost(Hero) / 4", .{});
            try self.advance();
            const tok = try self.expect(.number);
            divisor = std.fmt.parseInt(u32, tok.slice, 10) catch 0;
            if (divisor == 0) return self.error_at(tok, "a divisor is a whole number from 1 to 4294967295", .{});
        }
        return Stmt{ .adjust = .{ .target = target, .lower = lower, .amount = amount, .scale = scale, .divisor = divisor, .line = @intCast(start.line), .col = @intCast(start.col) } };
    }

    /// `from <n>` and `take <n>` after a choice's `where` (P74-20, D-369), each optional and on
    /// the choice's line. Plain words, so neither is reserved.
    const ChoiceWindow = struct { from: ?NumberTerm = null, take: ?u8 = null };

    fn parse_choice_window(self: *Parser, line: u32) !ChoiceWindow {
        var out: ChoiceWindow = .{};
        if (self.current.tag == .identifier and self.current.line == line and std.mem.eql(u8, self.current.slice, "from")) {
            try self.advance();
            out.from = try self.parse_number_term();
        }
        if (self.current.tag == .identifier and self.current.line == line and std.mem.eql(u8, self.current.slice, "take")) {
            try self.advance();
            const tok = self.current;
            if (tok.tag != .number) return self.error_at(tok, "'take' needs a whole number from 1 to 9", .{});
            const n = std.fmt.parseInt(u8, tok.slice, 10) catch 0;
            if (n < 1 or n > 9) return self.error_at(tok, "'take' needs a whole number from 1 to 9", .{});
            try self.advance();
            out.take = n;
        }
        return out;
    }

    fn parse_number_term(self: *Parser) !NumberTerm {
        if (self.current.tag == .number) {
            const tok = self.current;
            try self.advance();
            return .{ .literal = tok.slice };
        }
        if (self.current.tag != .identifier) return self.error_at(self.current, "expected a whole number or a property, such as 5 or Boost(Hero)", .{});
        return .{ .fact = try self.parse_fact_pattern() };
    }

    /// `pick v where Rel(...) [weighted by W(v)] into Rel(S)` (P74-21, D-370). Null, consuming
    /// nothing, unless `pick` is followed on its line by a name and `where`, so `pick` stays
    /// usable as a name. One pattern argument may read a property, `Rel(Current(Player), v)`.
    fn take_pick(self: *Parser, start: Token) !?Stmt {
        if (!std.mem.eql(u8, start.slice, "pick") or self.current.slice.ptr != start.slice.ptr) return null;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        try self.advance();
        const var_tok = self.current;
        const is_pick = var_tok.tag == .identifier and var_tok.line == start.line and blk: {
            try self.advance();
            break :blk std.mem.eql(u8, self.current.slice, "where") and self.current.line == start.line;
        };
        if (!is_pick) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return null;
        }
        try self.advance();
        const rel_tok = try self.expect(.identifier);
        _ = try self.expect(.lparen);
        var args = std.array_list.Managed([]const u8).init(self.allocator);
        var read: ?FactPattern = null;
        while (self.current.tag != .rparen and self.current.tag != .eof) {
            const arg = try self.expect(.identifier);
            if (self.current.tag == .lparen) {
                if (read != null) return self.error_at(arg, "a pick's pattern may read one property, such as Unseen(Current(Player), e)", .{});
                read = try self.finish_fact_pattern(arg.slice);
            }
            try args.append(arg.slice);
            if (self.current.tag == .comma) try self.advance();
        }
        _ = try self.expect(.rparen);
        if (args.items.len == 0) return self.error_at(rel_tok, "fact pattern '{s}' expects at least one argument", .{rel_tok.slice});
        try self.fact_uses.append(self.allocator, .{ .relation = rel_tok.slice, .count = args.items.len, .at = rel_tok, .third = null });
        var weight: ?FactPattern = null;
        if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "weighted")) {
            try self.advance();
            try self.take_word("by");
            weight = try self.parse_fact_pattern();
        }
        try self.take_word("into");
        const target = try self.parse_fact_pattern();
        return Stmt{ .pick_into = .{
            .variable = var_tok.slice,
            .pattern = .{ .relation = rel_tok.slice, .args = try args.toOwnedSlice() },
            .read = read,
            .weight = weight,
            .target = target,
            .line = @intCast(start.line),
            .col = @intCast(start.col),
        } };
    }

    /// `ask Player "prompt" into Rel` or `into Rel(S)` (P74-10, D-362). Null, consuming
    /// nothing, unless `ask` is followed on its line by a name and quoted words, so `ask` stays
    /// usable as a name.
    fn take_ask(self: *Parser, start: Token) !?Stmt {
        if (!std.mem.eql(u8, start.slice, "ask") or self.current.slice.ptr != start.slice.ptr) return null;
        const save_lexer = self.lexer.*;
        const save_current = self.current;
        const save_last = self.last_line;
        try self.advance();
        const asked_tok = self.current;
        const is_ask = asked_tok.tag == .identifier and asked_tok.line == start.line and blk: {
            try self.advance();
            break :blk self.current.tag == .string_literal and self.current.line == start.line;
        };
        if (!is_ask) {
            self.lexer.* = save_lexer;
            self.current = save_current;
            self.last_line = save_last;
            return null;
        }
        const prompt = try self.take_one_row("an 'ask' prompt");
        if (!(self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "into") and self.current.line == start.line))
            return self.error_at(self.current, "'ask' needs 'into' and a property, such as ask {s} \"What is your name?\" into Name", .{asked_tok.slice});
        try self.advance();
        const rel_tok = try self.expect(.identifier);
        const target: FactPattern = if (self.current.tag == .lparen or self.current.tag == .lbracket)
            try self.finish_fact_pattern(rel_tok.slice)
        else blk: {
            const args = try self.allocator.alloc([]const u8, 1);
            args[0] = asked_tok.slice;
            break :blk .{ .relation = rel_tok.slice, .args = args };
        };
        return Stmt{ .ask = .{ .asked = asked_tok.slice, .prompt = prompt, .target = target, .line = @intCast(start.line), .col = @intCast(start.col) } };
    }

    /// `forget Rel(...)`, or `forget everything about <Subject>` (P74-22, D-371). A relation
    /// name starts with a capital, so the lowercase `everything` cannot be one.
    fn parse_forget_stmt(self: *Parser) !Stmt {
        const start = self.current;
        try self.advance();
        if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "everything")) {
            try self.advance();
            try self.take_word("about");
            const subject = try self.parse_name();
            return .{ .forget_subject = .{ .subject = subject, .line = @intCast(start.line), .col = @intCast(start.col) } };
        }
        const pat = try self.parse_fact_pattern();
        return .{ .forget = .{ .relation = pat.relation, .args = pat.args } };
    }

    /// `roll NdM into Rel(S)` or `roll A to B into Rel(S)` (P74-07, D-358).
    fn parse_roll_into(self: *Parser) !Stmt {
        const start = self.current;
        try self.advance();
        var stmt: @FieldType(Stmt, "roll_into") = .{ .target = undefined, .line = @intCast(start.line), .col = @intCast(start.col) };
        if (self.current.tag == .dice) {
            const dice_tok = self.current;
            try self.advance();
            var it = std.mem.splitScalar(u8, dice_tok.slice, 'd');
            stmt.count = try self.parse_number(u8, dice_tok, "dice expression", it.next() orelse "");
            stmt.sides = try self.parse_number(u8, dice_tok, "dice expression", it.next() orelse "");
            if (stmt.count == 0 or stmt.sides == 0) return self.error_at(dice_tok, "dice roll at least one die of at least one side, such as 2d6", .{});
        } else if (self.current.tag == .number) {
            stmt.low = self.current.slice;
            try self.advance();
            _ = try self.expect(.kw_to);
            stmt.high = (try self.expect(.number)).slice;
        } else return self.error_at(self.current, "'roll' into a property takes dice or a span, such as roll 2d6 into Rel(Hero) or roll 3 to 18 into Rel(Hero)", .{});
        try self.take_word("into");
        stmt.target = try self.parse_fact_pattern();
        return Stmt{ .roll_into = stmt };
    }

    fn parse_remember_stmt(self: *Parser) !Stmt {
        const remember_line: u32 = @intCast(self.current.line);
        try self.advance(); // consume 'remember'
        if (self.current.tag == .colon) try self.advance();
        const pat = try self.parse_fact_pattern();
        var ttl: u32 = 0;
        if (self.current.tag == .kw_for) {
            try self.advance();
            const num_tok = try self.expect(.number);
            _ = try self.expect(.kw_ticks);
            ttl = try self.parse_number(u32, num_tok, "tick count", num_tok.slice);
        }
        return Stmt{
            .remember = .{
                .relation = pat.relation,
                .args = pat.args,
                .ttl_ticks = ttl,
                .line = remember_line,
            },
        };
    }

    fn finish_fact_pattern(self: *Parser, rel_name: []const u8) !FactPattern {
        const is_bracket = self.current.tag == .lbracket;
        if (is_bracket) {
            try self.removed(self.current, "BeSpoke 2.0 removed square brackets around a fact's names; write 'Rel(A, B)'");
            const open = self.offset_of(self.current);
            try self.edit(open, open + 1, "(", true);
            try self.advance();
        } else {
            _ = try self.expect(.lparen);
        }
        var args = std.array_list.Managed([]const u8).init(self.allocator);
        const end_tag = if (is_bracket) TokenTag.rbracket else TokenTag.rparen;
        const first = self.current;
        var third: ?Token = null;
        while (self.current.tag != end_tag and self.current.tag != .eof) {
            if (args.items.len == 2) third = self.current;
            try args.append(self.current.slice);
            try self.advance();
            if (self.current.tag == .comma) try self.advance();
        }
        if (is_bracket and self.current.tag == end_tag) {
            const close = self.offset_of(self.current);
            try self.edit(close, close + 1, ")", false);
        }
        _ = try self.expect(end_tag);
        if (args.items.len == 0) {
            return self.set_error("fact pattern '{s}' expects at least one argument", .{rel_name});
        }
        try self.fact_uses.append(self.allocator, .{ .relation = rel_name, .count = args.items.len, .at = first, .third = third });

        return FactPattern{
            .relation = rel_name,
            .args = try args.toOwnedSlice(),
        };
    }

    /// The facts after `where` (or `when`), joined by `and` or a comma. A cue or verb handler's
    /// clause, or a `when` rule's, may be negated with `!` or `not` (D-271) and joined by `or`
    /// (P73-11, D-349); a choice's may do neither, since its `if not` and `if A or B` say so.
    /// `or` follows D-335: all `and` or all `or` at one level, parentheses to mix. The result is
    /// a flat list, each pattern tagged with the `or` branch it is in.
    fn parse_where_clauses(self: *Parser, list: *std.array_list.Managed(FactPattern), allow_negation: bool) !void {
        if (!allow_negation) {
            while (true) {
                if (self.current.tag == .kw_not) return self.set_error("a choice's 'where' cannot be negated; write 'if not <Fact>' instead", .{});
                const pat = try self.parse_fact_pattern();
                try list.append(pat);
                if (self.current.tag == .kw_and or self.current.tag == .comma) {
                    try self.old_comma();
                    try self.advance();
                } else if (self.current.tag == .kw_or) {
                    return self.set_error("a choice's 'where' joins facts with 'and' only; write 'if A or B' for either", .{});
                } else break;
            }
            return;
        }
        const first = try self.parse_branch_term();
        try self.flatten_branches(list, try self.parse_branch_rest(first));
    }

    /// After a `when Rel(...)` first fact has been read: the rest of its `and` / `or` chain.
    fn finish_where_clauses(self: *Parser, list: *std.array_list.Managed(FactPattern), first_pat: FactPattern) !void {
        const first = try self.single_branch(first_pat);
        try self.flatten_branches(list, try self.parse_branch_rest(first));
    }

    /// `or` branches, each a conjunction of patterns.
    const Branches = []const []const FactPattern;

    fn single_branch(self: *Parser, pat: FactPattern) !Branches {
        const one = try self.allocator.alloc(FactPattern, 1);
        one[0] = pat;
        const all = try self.allocator.alloc([]const FactPattern, 1);
        all[0] = one;
        return all;
    }

    fn parse_branch_term(self: *Parser) anyerror!Branches {
        if (self.current.tag == .lparen) {
            try self.advance();
            const first = try self.parse_branch_term();
            const inner = try self.parse_branch_rest(first);
            _ = try self.expect(.rparen);
            return inner;
        }
        var negated = false;
        if (self.current.tag == .kw_not) {
            try self.old_bang();
            try self.advance();
            if (self.current.tag == .lparen) return self.set_error("'not' takes one fact here; write 'not Rel(...)', not 'not (...)'", .{});
            negated = true;
        }
        var pat = try self.parse_fact_pattern();
        pat.negated = negated;
        return self.single_branch(pat);
    }

    /// Joins terms by `and` / a comma (every branch of one meets every branch of the next) or by
    /// `or` (the branches follow one another). Mixing the two at one level is refused (D-335).
    fn parse_branch_rest(self: *Parser, first: Branches) !Branches {
        var acc = first;
        var seen_and = false;
        var seen_or = false;
        while (true) {
            const tag = self.current.tag;
            if (tag != .kw_and and tag != .comma and tag != .kw_or) break;
            if (tag == .kw_or) {
                if (seen_and) return self.set_error("'and' and 'or' in one condition need parentheses to say which binds first", .{});
                seen_or = true;
            } else {
                if (seen_or) return self.set_error("'and' and 'or' in one condition need parentheses to say which binds first", .{});
                seen_and = true;
            }
            try self.old_comma();
            try self.advance();
            const next = try self.parse_branch_term();
            var out = std.array_list.Managed([]const FactPattern).init(self.allocator);
            if (tag == .kw_or) {
                try out.appendSlice(acc);
                try out.appendSlice(next);
            } else {
                for (acc) |left| for (next) |right| {
                    const joined = try self.allocator.alloc(FactPattern, left.len + right.len);
                    @memcpy(joined[0..left.len], left);
                    @memcpy(joined[left.len..], right);
                    try out.append(joined);
                    if (out.items.len > MAX_OR_BRANCHES) return self.set_error("a 'when' or 'where' may have at most {d} 'or' branches", .{MAX_OR_BRANCHES});
                };
            }
            if (out.items.len > MAX_OR_BRANCHES) return self.set_error("a 'when' or 'where' may have at most {d} 'or' branches", .{MAX_OR_BRANCHES});
            acc = try out.toOwnedSlice();
        }
        return acc;
    }

    fn flatten_branches(self: *Parser, list: *std.array_list.Managed(FactPattern), branches: Branches) !void {
        _ = self;
        for (branches, 0..) |branch, g| for (branch) |pat| {
            var tagged = pat;
            tagged.group = @intCast(g);
            try list.append(tagged);
        };
    }

    fn parse_fact_pattern(self: *Parser) !FactPattern {
        const rel_name = (try self.expect(.identifier)).slice;
        return self.finish_fact_pattern(rel_name);
    }

    fn parse_number(self: *Parser, comptime T: type, tok: Token, what: []const u8, bytes: []const u8) !T {
        return std.fmt.parseInt(T, bytes, 10) catch |err| {
            self.record_error(tok, "invalid {s}: '{s}'", .{ what, tok.slice });
            return err;
        };
    }

    /// A condition (P73-01, D-335): one term, or terms joined all by `and` or all by `or`.
    /// Mixing the two needs parentheses, so no precedence rule hides what a line means.
    fn parse_expr(self: *Parser) !Expr {
        const first = try self.parse_condition_term();
        if (self.current.tag == .comma)
            return self.set_error("join conditions with 'and' (a comma joins them only in 'when' rules and 'where' guards)", .{});
        const op = self.current.tag;
        if (op != .kw_and and op != .kw_or) return first;
        var parts = std.array_list.Managed(Expr).init(self.allocator);
        try parts.append(first);
        while (self.current.tag == op) {
            try self.advance();
            try parts.append(try self.parse_condition_term());
        }
        if (self.current.tag == .kw_and or self.current.tag == .kw_or)
            return self.set_error("'and' and 'or' in one condition need parentheses: write '(A and B) or C' or 'A and (B or C)'", .{});
        const slice = try parts.toOwnedSlice();
        return if (op == .kw_and) Expr{ .all_of = slice } else Expr{ .any_of = slice };
    }

    /// One term of a condition: a parenthesised condition, `not (...)`, or a single condition.
    // An explicit error set breaks the inferred-set loop with parse_expr, which nests in it.
    fn parse_condition_term(self: *Parser) anyerror!Expr {
        if (self.current.tag == .lparen) {
            try self.advance();
            const inner = try self.parse_expr();
            _ = try self.expect(.rparen);
            return inner;
        }
        if (self.current.tag == .kw_not) {
            try self.old_bang();
            try self.advance();
            if (self.current.tag == .lparen) {
                const inner = try self.allocator.create(Expr);
                inner.* = try self.parse_condition_term();
                return Expr{ .not_group = inner };
            }
            return Expr{ .not_fact = try self.parse_fact_pattern() };
        }
        return self.parse_condition_atom();
    }

    fn parse_condition_atom(self: *Parser) !Expr {
        if (self.current.tag == .kw_roll) {
            try self.advance();
            const dice_tok = try self.expect(.dice); // e.g. "2d6"
            // Parse "2d6"
            var it = std.mem.splitScalar(u8, dice_tok.slice, 'd');
            const count_str = it.next() orelse "1";
            const sides_str = it.next() orelse "6";
            const count = try self.parse_number(u8, dice_tok, "dice expression", count_str);
            const sides = try self.parse_number(u8, dice_tok, "dice expression", sides_str);

            _ = try self.expect(.gte);
            const num_tok = try self.expect(.number);
            const thresh = try self.parse_number(u32, num_tok, "roll threshold", num_tok.slice);
            return Expr{ .roll_gte = .{ .count = count, .sides = sides, .threshold = thresh } };
        } else if (self.current.tag == .number) {
            const threshold_tok = self.current;
            try self.advance();
            const threshold = try self.parse_number(u32, threshold_tok, "aggregate threshold", threshold_tok.slice);
            const word = (try self.expect(.identifier)).slice;
            const weighted = std.mem.eql(u8, word, "points");
            if (weighted) {
                const of = (try self.expect(.identifier)).slice;
                if (!std.mem.eql(u8, of, "of"))
                    return self.set_error("points condition expects 'points of <Fact>'", .{});
            } else if (!std.mem.eql(u8, word, "of")) {
                return self.set_error("aggregate condition expects '<n> of <Fact>' or '<n> points of <Fact>'", .{});
            }
            const pattern = try self.parse_fact_pattern();
            if (pattern.args.len == 0 or pattern.args.len > 2)
                return self.set_error("aggregate condition pattern needs one or two arguments", .{});
            return if (weighted)
                Expr{ .points_at_least = .{ .pattern = pattern, .threshold = threshold } }
            else
                Expr{ .count_at_least = .{ .pattern = pattern, .threshold = threshold } };
        } else if (self.current.tag == .identifier) {
            const first = try self.parse_name();
            if (self.current.tag == .kw_is or self.current.tag == .kw_are) {
                try self.advance();
                var is_neg = false;
                if (self.current.tag == .kw_not) {
                    try self.old_bang();
                    is_neg = true;
                    try self.advance();
                }
                // `A is near B` (D-229).
                if (self.current.tag == .identifier and std.mem.eql(u8, self.current.slice, "near")) {
                    try self.advance();
                    const other = try self.parse_name();
                    return Expr{ .near = .{ .a = first, .b = other, .negated = is_neg } };
                }
                const state = try self.state_word(try self.parse_name());
                if (self.current.tag == .kw_with) try self.advance();
                var pat_args = try self.allocator.alloc([]const u8, 1);
                pat_args[0] = first;
                if (is_neg) {
                    return Expr{ .not_fact = .{ .relation = state, .args = pat_args } };
                } else {
                    return Expr{ .has_fact = .{ .relation = state, .args = pat_args } };
                }
            } else if (self.current.tag == .kw_say) {
                try self.advance(); // e.g. "Hero says 'Hello!'"
                const txt = if (self.current.tag == .string_literal)
                    (try self.expect(.string_literal)).slice
                else
                    try self.parse_name();
                var pat_args = try self.allocator.alloc([]const u8, 2);
                pat_args[0] = first;
                pat_args[1] = txt;
                return Expr{ .has_fact = .{ .relation = "Said", .args = pat_args } };
            } else {
                const pat = try self.finish_fact_pattern(first);
                const op: ?CompareOp = switch (self.current.tag) {
                    .gte => .gte,
                    .gt => .gt,
                    .lte => .lte,
                    .lt => .lt,
                    else => null,
                };
                if (op) |o| {
                    if (pat.args.len != 1)
                        return self.set_error("a comparison reads one value: write 'Gold(Hero) >= 3', naming only the subject", .{});
                    const word = self.current.slice;
                    try self.advance();
                    if (self.current.tag == .identifier) {
                        const name = self.current;
                        try self.advance();
                        if (self.current.tag != .lparen and self.current.tag != .lbracket)
                            return self.error_at(name, "expected a whole number or a property, such as Mask(Hero), after '{s}', found '{s}'", .{ word, name.slice });
                        const right = try self.finish_fact_pattern(name.slice);
                        if (right.args.len != 1 or std.mem.eql(u8, right.args[0], "_"))
                            return self.set_error("a comparison reads one value on each side: write 'Rep(Hero) >= Mask(Hero)', naming one subject", .{});
                        return Expr{ .compare = .{ .pattern = pat, .op = o, .value = "", .right = right } };
                    }
                    if (self.current.tag != .number)
                        return self.set_error("expected a whole number or a property after '{s}', found '{s}'", .{ word, self.current.slice });
                    const value = self.current.slice;
                    try self.advance();
                    return Expr{ .compare = .{ .pattern = pat, .op = o, .value = value } };
                }
                return Expr{ .has_fact = pat };
            }
        } else {
            const pat = try self.parse_fact_pattern();
            return Expr{ .has_fact = pat };
        }
    }
};

test "P44-02: parser recognizes count and points conditions" {
    const testing = std.testing;
    const source =
        \\entity Hero
        \\relation Clue(clue, points)
        \\routine Audit(Hero):
        \\  if 2 of Clue(_):
        \\    wait until 6 points of Clue(Hero, _)
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var lexer = Lexer.init(arena.allocator(), source);
    defer lexer.deinit();
    var parser = try Parser.init(arena.allocator(), &lexer);
    var ast = try parser.parse_program();
    defer ast.deinit();

    const body = ast.routines.items[0].body;
    const count = body[0].if_stmt.cond.count_at_least;
    try testing.expectEqual(@as(u32, 2), count.threshold);
    try testing.expectEqualStrings("Clue", count.pattern.relation);
    try testing.expectEqualStrings("_", count.pattern.args[0]);

    const points = body[0].if_stmt.body[0].wait_until.points_at_least;
    try testing.expectEqual(@as(u32, 6), points.threshold);
    try testing.expectEqualStrings("Clue", points.pattern.relation);
    try testing.expectEqualStrings("Hero", points.pattern.args[0]);
    try testing.expectEqualStrings("_", points.pattern.args[1]);
}

test "P4-02: parser parses complete tavern heist AST" {
    const testing = std.testing;
    const script =
        \\entity Guard, Bard, Cat, Cheese
        \\relation Carries(holder, item)
        \\relation CharmedBy(listener, musician)
        \\
        \\remember Carries(Guard, Cheese)
        \\
        \\routine Patrol(Guard):
        \\  loop:
        \\    walk Guard to Cellar
        \\    wait 120 ticks
        \\
        \\on cue PlayLute(Bard, target):
        \\  if roll 2d6 >= 8:
        \\    remember CharmedBy(target, Bard) for 180 ticks
        \\
        \\when CharmedBy(listener, musician):
        \\  interrupt listener with:
        \\    face listener toward musician
        \\    wait until not CharmedBy(listener, musician)
        \\
        \\on cue Steal(Cat, victim) where CharmedBy(victim, _) and Carries(victim, loot):
        \\  forget Carries(victim, loot)
        \\  remember Carries(Cat, loot)
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, script);
    defer lexer.deinit();

    var parser = try Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();
    _ = &ast;

    try testing.expectEqual(@as(usize, 4), ast.entities.items.len);
    try testing.expectEqual(@as(usize, 2), ast.relations.items.len);
    try testing.expectEqual(@as(usize, 1), ast.initial_stmts.items.len);
    try testing.expectEqual(@as(usize, 1), ast.routines.items.len);
    try testing.expectEqual(@as(usize, 2), ast.cue_handlers.items.len);
    try testing.expectEqual(@as(usize, 1), ast.when_rules.items.len);
}

test "P8-01: multi-clause when rule parsing" {
    const testing = std.testing;
    const script =
        \\entity Guard, Bard, Cheese
        \\relation Carries(holder, item)
        \\relation CharmedBy(listener, musician)
        \\
        \\when Carries(Guard, Cheese) and CharmedBy(Guard, Bard):
        \\  interrupt Guard with:
        \\    face Guard toward Bard
        \\    wait 10 ticks
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, script);
    defer lexer.deinit();

    var parser = try Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    try testing.expectEqual(@as(usize, 1), ast.when_rules.items.len);
    const rule = ast.when_rules.items[0];
    try testing.expectEqual(@as(usize, 2), rule.trigger_patterns.len);
    try testing.expectEqualStrings("Carries", rule.trigger_patterns[0].relation);
    try testing.expectEqualStrings("CharmedBy", rule.trigger_patterns[1].relation);
}

test "P10-01: parser parses stageplay taxonomy, state declarations, and falling-edge/expiration rules" {
    const testing = std.testing;
    const script =
        \\scene Spitting Competition:
        \\cast: Hero, Organiser, Onlookers
        \\props: Flags
        \\marks: Starting Line, Looking Offstage
        \\
        \\Tampered with is a state, which can be tampered with or not tampered with.
        \\Distracted is a state, which can be distracted or not distracted.
        \\
        \\remember: Carries(Hero, Horn) ~ inline comment
        \\now Flags are tampered with
        \\
        \\routine EggingCrowd(Organiser):
        \\  loop:
        \\    walk Organiser to Onlookers
        \\    say Organiser to Onlookers: "Come on!"
        \\    wait 30 ticks
        \\
        \\when Wind is blowing:
        \\  interrupt Organiser with:
        \\    animate wind-blowing
        \\
        \\when Wind stops blowing:
        \\  interrupt Organiser with:
        \\    stop animate wind-blowing
        \\
        \\when Organiser forgets Distracted:
        \\  interrupt Organiser with:
        \\    walk Organiser to Starting Line
        \\    done
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, script);
    defer lexer.deinit();

    var parser = try Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    try testing.expectEqual(@as(usize, 1), ast.scenes.items.len);
    try testing.expectEqualStrings("Spitting Competition", ast.scenes.items[0]);

    try testing.expectEqual(@as(usize, 3), ast.cast.items.len);
    try testing.expectEqualStrings("Hero", ast.cast.items[0]);
    try testing.expectEqualStrings("Organiser", ast.cast.items[1]);
    try testing.expectEqualStrings("Onlookers", ast.cast.items[2]);

    try testing.expectEqual(@as(usize, 1), ast.props.items.len);
    try testing.expectEqualStrings("Flags", ast.props.items[0]);

    try testing.expectEqual(@as(usize, 2), ast.marks.items.len);
    try testing.expectEqualStrings("Starting Line", ast.marks.items[0]);
    try testing.expectEqualStrings("Looking Offstage", ast.marks.items[1]);

    try testing.expectEqual(@as(usize, 3), ast.when_rules.items.len);
    try testing.expectEqual(WhenEdge.rising, ast.when_rules.items[0].edge);
    try testing.expectEqual(WhenEdge.falling, ast.when_rules.items[1].edge);
    try testing.expectEqual(WhenEdge.on_expire, ast.when_rules.items[2].edge);
}

test "P12-01: parser parses scene transition statements" {
    const testing = std.testing;
    const script =
        \\scene Tavern:
        \\cast: Hero
        \\transition to scene Wine Cellar
        \\
        \\routine EnterCellar(Hero):
        \\  transition to scene Wine Cellar
        \\  wait 10 ticks
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, script);
    defer lexer.deinit();

    var parser = try Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    // Verify top-level initial transition statement
    try testing.expectEqual(@as(usize, 1), ast.initial_stmts.items.len);
    switch (ast.initial_stmts.items[0]) {
        .transition_scene => |ts| try testing.expectEqualStrings("Wine Cellar", ts.target_scene),
        else => try testing.expect(false),
    }

    // Verify routine statement transition
    try testing.expectEqual(@as(usize, 1), ast.routines.items.len);
    const routine = ast.routines.items[0];
    try testing.expectEqualStrings("EnterCellar", routine.name);
    try testing.expectEqual(@as(usize, 2), routine.body.len);
    switch (routine.body[0]) {
        .transition_scene => |ts| try testing.expectEqualStrings("Wine Cellar", ts.target_scene),
        else => try testing.expect(false),
    }
}

test "P12-02: parser groups multiple scenes with scoped cast, props, and marks" {
    const testing = std.testing;
    const script =
        \\scene Tavern:
        \\cast: Hero, Barkeep
        \\props: Mug
        \\marks: Hearth, Counter
        \\
        \\scene Wine Cellar:
        \\cast: Guard
        \\props: Cask
        \\marks: CaskMark, SecretDoor
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, script);
    defer lexer.deinit();

    var parser = try Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    try testing.expectEqual(@as(usize, 2), ast.scene_defs.items.len);

    const s1 = ast.scene_defs.items[0];
    try testing.expectEqualStrings("Tavern", s1.name);
    try testing.expectEqual(@as(usize, 2), s1.cast.items.len);
    try testing.expectEqualStrings("Hero", s1.cast.items[0]);
    try testing.expectEqualStrings("Barkeep", s1.cast.items[1]);
    try testing.expectEqual(@as(usize, 1), s1.props.items.len);
    try testing.expectEqualStrings("Mug", s1.props.items[0]);
    try testing.expectEqual(@as(usize, 2), s1.marks.items.len);
    try testing.expectEqualStrings("Hearth", s1.marks.items[0]);
    try testing.expectEqualStrings("Counter", s1.marks.items[1]);

    const s2 = ast.scene_defs.items[1];
    try testing.expectEqualStrings("Wine Cellar", s2.name);
    try testing.expectEqual(@as(usize, 1), s2.cast.items.len);
    try testing.expectEqualStrings("Guard", s2.cast.items[0]);
    try testing.expectEqual(@as(usize, 1), s2.props.items.len);
    try testing.expectEqualStrings("Cask", s2.props.items[0]);
    try testing.expectEqual(@as(usize, 2), s2.marks.items.len);
    try testing.expectEqualStrings("CaskMark", s2.marks.items[0]);
    try testing.expectEqualStrings("SecretDoor", s2.marks.items[1]);
}

test "P13-01: parser parses conditionally guarded dialogue choice blocks" {
    const testing = std.testing;
    const script =
        \\routine TalkToClerk(Hero):
        \\  choice "I'd like to rent a motorcycle." if Carries(Hero, License):
        \\    say Clerk: "Here are the keys."
        \\  choice "Do you know whose cat that is?" if not KnowsAboutCat(Hero):
        \\    say Clerk: "It belongs to the rector."
        \\    remember KnowsAboutCat(Hero, true)
        \\  choice "Just browsing, thanks.":
        \\    say Clerk: "Good day!"
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, script);
    defer lexer.deinit();

    var parser = try Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    try testing.expectEqual(@as(usize, 1), ast.routines.items.len);
    const r = ast.routines.items[0];
    try testing.expectEqualStrings("TalkToClerk", r.name);
    try testing.expectEqual(@as(usize, 1), r.body.len);

    switch (r.body[0]) {
        .choice_block => |choices| {
            try testing.expectEqual(@as(usize, 3), choices.len);

            // Choice 0: Carries(Hero, License) guard
            try testing.expectEqualStrings("I'd like to rent a motorcycle.", choices[0].text);
            try testing.expect(choices[0].guard != null);
            switch (choices[0].guard.?) {
                .has_fact => |pat| {
                    try testing.expectEqualStrings("Carries", pat.relation);
                    try testing.expectEqual(@as(usize, 2), pat.args.len);
                    try testing.expectEqualStrings("Hero", pat.args[0]);
                    try testing.expectEqualStrings("License", pat.args[1]);
                },
                else => try testing.expect(false),
            }
            try testing.expectEqual(@as(usize, 1), choices[0].body.len);

            // Choice 1: not KnowsAboutCat(Hero) guard
            try testing.expectEqualStrings("Do you know whose cat that is?", choices[1].text);
            try testing.expect(choices[1].guard != null);
            switch (choices[1].guard.?) {
                .not_fact => |pat| {
                    try testing.expectEqualStrings("KnowsAboutCat", pat.relation);
                    try testing.expectEqual(@as(usize, 1), pat.args.len);
                    try testing.expectEqualStrings("Hero", pat.args[0]);
                },
                else => try testing.expect(false),
            }
            try testing.expectEqual(@as(usize, 2), choices[1].body.len);

            // Choice 2: unconditional
            try testing.expectEqualStrings("Just browsing, thanks.", choices[2].text);
            try testing.expect(choices[2].guard == null);
            try testing.expectEqual(@as(usize, 1), choices[2].body.len);
        },
        else => try testing.expect(false),
    }
}

test "P13-01: parser parses relational where-clause guarded dialogue choices" {
    const testing = std.testing;
    const script =
        \\routine BarbDuel(Tamsin):
        \\  choice "Good, then that means I can still wipe the floor with you." where MasteredReply(Tamsin, ReplyMop) and Counters(ReplyMop, BarbMop):
        \\    say Tamsin: "Good, then that means I can still wipe the floor with you."
        \\  choice "Er... is that the time?":
        \\    say Tamsin: "Er... is that the time?"
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, script);
    defer lexer.deinit();
    var parser = try Parser.init(alloc, &lexer);
    var ast = try parser.parse_program();
    defer ast.deinit();

    try testing.expectEqual(@as(usize, 1), ast.routines.items.len);
    const r = ast.routines.items[0];
    switch (r.body[0]) {
        .choice_block => |choices| {
            try testing.expectEqual(@as(usize, 2), choices.len);
            try testing.expectEqualStrings("Good, then that means I can still wipe the floor with you.", choices[0].text);
            try testing.expectEqual(@as(usize, 2), choices[0].where_patterns.len);
            try testing.expectEqualStrings("MasteredReply", choices[0].where_patterns[0].relation);
            try testing.expectEqualStrings("Counters", choices[0].where_patterns[1].relation);
            try testing.expectEqualStrings("Er... is that the time?", choices[1].text);
            try testing.expectEqual(@as(usize, 0), choices[1].where_patterns.len);
        },
        else => try testing.expect(false),
    }
}

test "P15-03: parser captures accurate line and column diagnostics on syntax errors" {
    const testing = std.testing;
    const invalid_script =
        \\routine Patrol Guard):
        \\  walk Guard to Cellar
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, invalid_script);
    defer lexer.deinit();
    var parser = try Parser.init(alloc, &lexer);
    const result = parser.parse_program();
    try testing.expectError(error.UnexpectedToken, result);

    const diag = parser.get_diagnostic();
    try testing.expect(diag != null);
    try testing.expectEqual(@as(u32, 1), diag.?.line);
    try testing.expectEqual(@as(u32, 21), diag.?.column);
    try testing.expect(std.mem.indexOf(u8, diag.?.message, "expected ':'") != null);
}

fn expect_draft_error(source: []const u8, needle: []const u8, line: u32) !void {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, source);
    defer lexer.deinit();
    var parser = try Parser.init(alloc, &lexer);
    try testing.expectError(error.UnexpectedToken, parser.parse_program());
    const diag = parser.get_diagnostic().?;
    if (std.mem.indexOf(u8, diag.message, needle) == null) {
        std.debug.print("diagnostic was: {s}\n", .{diag.message});
        return error.TestUnexpectedResult;
    }
    try testing.expectEqual(line, diag.line);
}

test "P22-01: parser parses draft declarations with reverse and weave statements" {
    const testing = std.testing;
    const source =
        \\entity Player, Brazier
        \\draft Kindle(C, E, G, E) reverse Douse
        \\draft Mend(D, A, A, D)
        \\routine Ritual(Player):
        \\  weave Kindle on Brazier
        \\  weave Douse on Brazier
    ;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, source);
    defer lexer.deinit();
    var parser = try Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    try testing.expectEqual(@as(usize, 2), ast.drafts.items.len);
    const kindle = ast.drafts.items[0];
    try testing.expectEqualStrings("Kindle", kindle.name);
    try testing.expectEqualStrings("Douse", kindle.reverse_name.?);
    try testing.expect(std.mem.eql(Note, &kindle.notes, &[_]Note{ .C, .E, .G, .E }));
    try testing.expect(ast.drafts.items[1].reverse_name == null);

    const body = ast.routines.items[0].body;
    try testing.expectEqual(@as(usize, 2), body.len);
    try testing.expectEqualStrings("Kindle", body[0].weave.draft);
    try testing.expectEqualStrings("Brazier", body[0].weave.target);
    try testing.expectEqualStrings("Douse", body[1].weave.draft);
}

test "P22-01: parser rejects malformed and ambiguous drafts with located diagnostics" {
    try expect_draft_error("draft Kindle(C, E, H, E)", "unknown note 'H'", 1);
    try expect_draft_error("draft Kindle(C, E, G)", "has 3 notes", 1);
    try expect_draft_error("draft Kindle(C, E, G, E, C)", "more than 4 notes", 1);
    try expect_draft_error("draft Mend(D, A, A, D) reverse Rend", "palindrome", 1);
    try expect_draft_error("draft Kindle(C, E, G, E) reverse Kindle", "its own reverse", 1);
    try expect_draft_error(
        \\draft Kindle(C, E, G, E)
        \\draft Ember(E, G, E, C)
    , "same notes as draft 'Kindle'", 2);
    try expect_draft_error(
        \\draft Kindle(C, E, G, E) reverse Douse
        \\draft Douse(F, F, G, A)
    , "already declared", 2);
}

test "P22-01: parser rejects weaving undeclared drafts and top-level weaves" {
    try expect_draft_error(
        \\entity Player, Brazier
        \\routine Ritual(Player):
        \\  wait 1 ticks
        \\  weave Kindle on Brazier
    , "undeclared draft 'Kindle'", 4);
    try expect_draft_error(
        \\draft Kindle(C, E, G, E)
        \\weave Kindle on Brazier
    , "inside a routine", 2);
}

test "P69-02: parser parses echo draft, literal notes, dialogue echo, and rejects invalid echo forms" {
    const testing = std.testing;
    const source =
        \\entity Hero, Bell
        \\draft Chime(C, E, G, C5) reverse Unchime
        \\dialogue BellNote:
        \\  speaker Bell
        \\  say "Listen closely."
        \\  echo Unchime
        \\routine Listen(Hero):
        \\  echo Chime
        \\  echo(D, F, A, C5)
        \\  echo C, D, E, G
        \\  echo is faint
    ;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var lexer = Lexer.init(alloc, source);
    defer lexer.deinit();
    var parser = try Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    const body = ast.routines.items[0].body;
    try testing.expectEqual(@as(usize, 4), body.len);
    try testing.expectEqualStrings("Chime", body[0].echo_draft);
    try testing.expect(std.mem.eql(Note, &body[1].echo_notes, &[_]Note{ .D, .F, .A, .C5 }));
    try testing.expect(std.mem.eql(Note, &body[2].echo_notes, &[_]Note{ .C, .D, .E, .G }));
    try testing.expectEqualStrings("echo", body[3].remember.args[0]);

    try expect_draft_error(
        \\entity Hero
        \\routine Listen(Hero):
        \\  echo Missing
    , "echo of undeclared draft 'Missing'", 3);
    try expect_draft_error(
        \\entity Hero
        \\routine Listen(Hero):
        \\  echo(C, E, H, C5)
    , "unknown note 'H' in echo", 3);
    try expect_draft_error(
        \\entity Hero
        \\routine Listen(Hero):
        \\  echo(C, E, G)
    , "echo has 3 notes; expected 4", 3);
    try expect_draft_error(
        \\entity Hero
        \\routine Listen(Hero):
        \\  echo C, E, G
    , "echo has 3 notes; expected 4", 3);
}

test "P24-01: parser parses path declarations with locked facts and path-owned routines" {
    const testing = std.testing;
    const source =
        \\entity Hero
        \\relation ChosenWits(flag)
        \\relation ChosenFists(flag)
        \\path Wits:
        \\  remember ChosenWits(Hero)
        \\  routine WitsPlan(Hero):
        \\    remember ChosenWits(Hero)
        \\path Fists:
        \\  now Hero is ChosenFists
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, source);
    defer lexer.deinit();
    var parser = try Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    try testing.expectEqual(@as(usize, 2), ast.paths.items.len);
    try testing.expectEqualStrings("Wits", ast.paths.items[0].name);
    try testing.expectEqual(@as(usize, 1), ast.paths.items[0].facts.len);
    switch (ast.paths.items[0].facts[0]) {
        .remember => |r| try testing.expectEqualStrings("ChosenWits", r.relation),
        else => try testing.expect(false),
    }
    try testing.expectEqual(@as(usize, 1), ast.paths.items[0].routines.len);
    try testing.expectEqualStrings("WitsPlan", ast.paths.items[0].routines[0].name);
    try testing.expectEqualStrings("Hero", ast.paths.items[0].routines[0].entity);

    try testing.expectEqualStrings("Fists", ast.paths.items[1].name);
    try testing.expectEqual(@as(usize, 1), ast.paths.items[1].facts.len);
    try testing.expectEqual(@as(usize, 0), ast.paths.items[1].routines.len);
    switch (ast.paths.items[1].facts[0]) {
        .remember => |r| try testing.expectEqualStrings("ChosenFists", r.relation),
        else => try testing.expect(false),
    }
}

test "P44-07: a routine header takes multi-word names for itself and its actor" {
    const testing = std.testing;
    const source =
        \\routine Cheer(Judge Marrow):
        \\  remember Cheered("Judge Marrow")
        \\routine Judge Marrow(Judge Marrow):
        \\  remember Cheered("Judge Marrow")
    ;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var lexer = Lexer.init(arena.allocator(), source);
    defer lexer.deinit();
    var parser = try Parser.init(arena.allocator(), &lexer);
    const ast = try parser.parse_program();

    try testing.expectEqual(@as(usize, 2), ast.routines.items.len);
    try testing.expectEqualStrings("Cheer", ast.routines.items[0].name);
    try testing.expectEqualStrings("Judge Marrow", ast.routines.items[0].entity);
    // The multi-word name is the literal replacement for `during Judge Marrow:`.
    try testing.expectEqualStrings("Judge Marrow", ast.routines.items[1].name);
    try testing.expectEqualStrings("Judge Marrow", ast.routines.items[1].entity);
}

test "D-101: a quoted name keeps characters a word cannot, in scene, cast, props, marks, and transitions" {
    const testing = std.testing;
    const source =
        \\scene "Keeper's Lodge":
        \\cast: Hero, "Old Keeper's Dog"
        \\props: "Hero's Ledger"
        \\marks: LodgeDoor, "Keeper's Corner"
        \\
        \\scene Upper Yard:
        \\cast: Mate
        \\
        \\on cue Uses(Hero, LodgeDoor):
        \\  transition to scene "Keeper's Lodge"
    ;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var lexer = Lexer.init(arena.allocator(), source);
    defer lexer.deinit();
    var parser = try Parser.init(arena.allocator(), &lexer);
    const ast = try parser.parse_program();
    try testing.expectEqualStrings("Keeper's Lodge", ast.scenes.items[0]);
    // An unquoted name of several words still joins its words with single spaces.
    try testing.expectEqualStrings("Upper Yard", ast.scenes.items[1]);
    try testing.expectEqualStrings("Old Keeper's Dog", ast.cast.items[1]);
    try testing.expectEqualStrings("Hero's Ledger", ast.props.items[0]);
    var found_mark = false;
    for (ast.scene_defs.items[0].marks.items) |m| {
        if (std.mem.eql(u8, m, "Keeper's Corner")) found_mark = true;
    }
    try testing.expect(found_mark);
    switch (ast.cue_handlers.items[0].body[0]) {
        .transition_scene => |ts| try testing.expectEqualStrings("Keeper's Lodge", ts.target_scene),
        else => return error.TestUnexpectedResult,
    }
}

test "P38-01: parser rejects undocumented top-level text and body statements" {
    const cases = [_][]const u8{
        "mystery words\n",
        "routine Audit(Hero):\n  mystery words\n",
        "routine Audit(Hero):\n  wait forever\n",
        "routine Audit(Hero):\n  else:\n    wait 1 ticks\n",
    };
    for (cases) |source| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        var lexer = Lexer.init(arena.allocator(), source);
        defer lexer.deinit();
        var parser = try Parser.init(arena.allocator(), &lexer);
        try std.testing.expectError(error.UnexpectedToken, parser.parse_program());
        try std.testing.expect(parser.get_diagnostic() != null);
    }
}

fn expect_spellbook_error(source: []const u8, needle: []const u8) !void {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, source);
    defer lexer.deinit();
    var parser = try Parser.init(alloc, &lexer);
    try testing.expectError(error.UnexpectedToken, parser.parse_program());
    const diag = parser.get_diagnostic().?;
    if (std.mem.indexOf(u8, diag.message, needle) == null) {
        std.debug.print("diagnostic was: {s}\n", .{diag.message});
        return error.TestUnexpectedResult;
    }
}

test "P44-04: a spellbook declaration reads words in three kinds and the rows that combine them" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const source =
        \\spellbook Grimoire:
        \\  power Spark, Forge
        \\  element Ember
        \\  form Bolt, Ward
        \\  spell Kindle: Forge, Ember, Bolt
    ;
    var lexer = Lexer.init(arena.allocator(), source);
    defer lexer.deinit();
    var parser = try Parser.init(arena.allocator(), &lexer);
    var ast = try parser.parse_program();
    defer ast.deinit();

    try testing.expectEqual(@as(usize, 1), ast.spellbooks.items.len);
    const book = ast.spellbooks.items[0];
    try testing.expectEqualStrings("Grimoire", book.name);
    try testing.expectEqual(@as(usize, 5), book.words.len);
    try testing.expectEqual(spell_mod.Kind.power, book.words[0].kind);
    try testing.expectEqualStrings("Forge", book.words[1].name);
    try testing.expectEqual(spell_mod.Kind.element, book.words[2].kind);
    try testing.expectEqual(spell_mod.Kind.form, book.words[4].kind);
    try testing.expectEqual(@as(usize, 1), book.spells.len);
    try testing.expectEqualStrings("Kindle", book.spells[0].name);
    try testing.expectEqualStrings("Forge", book.spells[0].power);
    try testing.expectEqualStrings("Ember", book.spells[0].element);
    try testing.expectEqualStrings("Bolt", book.spells[0].form);
}

test "P44-04: parser rejects a misplaced or undeclared word, a repeated name, and a fourth word" {
    try expect_spellbook_error(
        \\spellbook G:
        \\  power Spark
        \\  element Ember
        \\  form Bolt
        \\  spell Kindle: Ember, Spark, Bolt
    , "puts 'Ember' in the power slot, but 'Ember' is a word of another kind");
    try expect_spellbook_error(
        \\spellbook G:
        \\  power Spark
        \\  element Ember
        \\  form Bolt
        \\  spell Kindle: Spark, Ember, Spark
    , "puts 'Spark' in the form slot, but 'Spark' is a word of another kind");
    try expect_spellbook_error(
        \\spellbook G:
        \\  power Spark
        \\  element Ember
        \\  form Bolt
        \\  spell Kindle: Spark, Ember, Smoke
    , "not a word of spellbook 'G'");
    try expect_spellbook_error(
        \\spellbook G:
        \\  power Spark, Spark
        \\  element Ember
        \\  form Bolt
        \\  spell Kindle: Spark, Ember, Bolt
    , "declares word 'Spark' twice");
    try expect_spellbook_error(
        \\spellbook G:
        \\  power Spark
        \\  element Ember
        \\  form Bolt
        \\  spell Kindle: Spark, Ember, Bolt
        \\  spell Kindle: Spark, Ember, Bolt
    , "declares spell 'Kindle' twice");
    try expect_spellbook_error(
        \\spellbook G:
        \\  power Spark
        \\  element Ember
        \\  form Bolt
        \\  spell Kindle: Spark, Ember, Bolt, Ward
    , "takes exactly three words");
    try expect_spellbook_error(
        \\spellbook G:
        \\  power Spark
        \\  element Ember
        \\  form Bolt
        \\  spell Kindle: Spark, Ember, Bolt
        \\  spell Douse: Spark, Ember, Bolt
    , "uses the same three words");
    try expect_spellbook_error(
        \\spellbook G:
        \\  power Spark
        \\  element Ember
        \\  form Bolt
        \\  spell Kindle: Spark, Ember, Bolt
        \\  power Kindle
    , "word 'Kindle' reuses a spell name");
    try expect_spellbook_error(
        \\spellbook G:
        \\  power Spark
        \\  element Ember
        \\  form Bolt
        \\  charm Kindle: Spark, Ember, Bolt
    , "unknown spellbook directive 'charm'");
}

test "P44-05: a decision declaration reads its actor, cue, trigger lines, and scored options" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const source =
        \\decision LeadAtTable:
        \\  actor Maren
        \\  fires CardPlayed
        \\  requires Turn(Maren)
        \\  unless Closed(Trick)
        \\  option SaltTwo:
        \\    picks 4 when SuitLed(Salt)
        \\    drops 2 when High(SaltThree)
        \\  option ReedOne:
        \\    picks 1 when NotLast(Maren)
    ;
    var lexer = Lexer.init(arena.allocator(), source);
    defer lexer.deinit();
    var parser = try Parser.init(arena.allocator(), &lexer);
    var ast = try parser.parse_program();
    defer ast.deinit();

    try testing.expectEqual(@as(usize, 1), ast.decisions.items.len);
    const decision = ast.decisions.items[0];
    try testing.expectEqualStrings("LeadAtTable", decision.name);
    try testing.expectEqualStrings("Maren", decision.actor);
    try testing.expectEqualStrings("CardPlayed", decision.cue);
    try testing.expectEqual(@as(usize, 2), decision.clauses.len);
    try testing.expectEqualStrings("Turn", decision.clauses[0].pattern.relation);
    try testing.expectEqual(false, decision.clauses[0].negated);
    try testing.expectEqual(true, decision.clauses[1].negated);
    try testing.expectEqual(@as(usize, 2), decision.options.len);
    try testing.expectEqualStrings("SaltTwo", decision.options[0].name);
    try testing.expectEqual(@as(usize, 2), decision.options[0].picks.len);
    try testing.expectEqual(@as(i32, 4), decision.options[0].picks[0].points);
    try testing.expectEqual(false, decision.options[0].picks[0].negated);
    try testing.expectEqual(@as(i32, -2), decision.options[0].picks[1].points);
    try testing.expectEqualStrings("High", decision.options[0].picks[1].pattern.relation);
    try testing.expectEqualStrings("ReedOne", decision.options[1].name);
}

test "P44-05: parser rejects a decision without a cue, an option without scores, and a repeated option" {
    try expect_decision_error(
        \\decision NoCue:
        \\  actor Maren
        \\  requires Turn(Maren)
        \\  option SaltTwo:
        \\    picks 1 when Open(Table)
    , "needs a cue");
    try expect_decision_error(
        \\decision NoOptions:
        \\  actor Maren
        \\  fires CardPlayed
        \\  requires Turn(Maren)
    , "between 1 and");
    try expect_decision_error(
        \\decision NoScores:
        \\  actor Maren
        \\  fires CardPlayed
        \\  requires Turn(Maren)
        \\  option SaltTwo:
        \\    picks 1 when Open(Table)
        \\  option SaltTwo:
        \\    picks 1 when Open(Table)
    , "declares option 'SaltTwo' twice");
    try expect_decision_error(
        \\decision NoTrigger:
        \\  actor Maren
        \\  fires CardPlayed
        \\  option SaltTwo:
        \\    picks 1 when Open(Table)
    , "at least one 'requires'");
    try expect_decision_error(
        \\decision TooManyPoints:
        \\  actor Maren
        \\  fires CardPlayed
        \\  requires Turn(Maren)
        \\  option SaltTwo:
        \\    picks 101 when Open(Table)
    , "use 1 to");
}

fn expect_decision_error(source: []const u8, needle: []const u8) !void {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var lexer = Lexer.init(alloc, source);
    defer lexer.deinit();
    var parser = try Parser.init(alloc, &lexer);
    try testing.expectError(error.UnexpectedToken, parser.parse_program());
    const diag = parser.get_diagnostic().?;
    if (std.mem.indexOf(u8, diag.message, needle) == null) {
        std.debug.print("diagnostic was: {s}\n", .{diag.message});
        return error.TestUnexpectedResult;
    }
}

test "P48-25: limit words accumulates across split power/element/form lines, and AST.deinit frees display_names/phrases" {
    const testing = std.testing;
    // Two power lines totaling 13 words exceed the default words limit of 12.
    const split_src =
        \\spellbook SplitWords:
        \\  power P1, P2, P3, P4, P5, P6, P7
        \\  power P8, P9, P10, P11, P12, P13
        \\  element Fire
        \\  form Bolt
        \\  spell Spark: P1, Fire, Bolt
        \\
    ;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var lex1 = Lexer.init(alloc, split_src);
    var p1 = try Parser.init(alloc, &lex1);
    try testing.expectError(error.UnexpectedToken, p1.parse_program());
    try testing.expect(std.mem.indexOf(u8, p1.get_diagnostic().?.message, "limit words") != null);

    // Adding `limit words 13` allows those 13 split power words to parse cleanly.
    var lex_ok = Lexer.init(alloc, "limit words 13\n" ++ split_src);
    var p_ok = try Parser.init(alloc, &lex_ok);
    _ = try p_ok.parse_program();

    // Non-arena AST.deinit frees display_names and phrases cleanly.
    const src =
        \\entity Hero
        \\name Hero: "The Traveler"
        \\phrase HintRoom: "Seek {room}."
        \\
    ;
    var lex2 = Lexer.init(alloc, src);
    var p2 = try Parser.init(alloc, &lex2);
    const parsed_ast = try p2.parse_program();
    try testing.expectEqual(@as(usize, 1), parsed_ast.display_names.items.len);
    try testing.expectEqual(@as(usize, 1), parsed_ast.phrases.items.len);
    var raw_ast = AST.init(testing.allocator);
    defer raw_ast.deinit();
    try raw_ast.display_names.append(testing.allocator, .{ .entity = "Hero", .text = "The Traveler" });
    try raw_ast.phrases.append(testing.allocator, .{ .key = "thing_fallback", .text = "object" });
}

test "D-193: only an opted-in root reads image files on a freestanding build" {
    try std.testing.expect(reads_image_files(.linux, false));
    try std.testing.expect(reads_image_files(.macos, false));
    try std.testing.expect(!reads_image_files(.freestanding, false));
    try std.testing.expect(reads_image_files(.freestanding, true));
    // The test runner's root declares nothing, so native tests keep the command line's rule.
    try std.testing.expect(!root_reads_image_files());
}

test "P69-03: parser parses constrained random drafts and rejects conflicting rules" {
    const testing = std.testing;
    const source =
        \\draft Open random palindrome up to E
        \\draft Invis random up to G needs G reverse Reveal
        \\draft Transcend random palindrome needs C5
    ;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var lexer = Lexer.init(alloc, source);
    defer lexer.deinit();
    var parser = try Parser.init(alloc, &lexer);
    const ast = try parser.parse_program();

    try testing.expectEqual(@as(usize, 3), ast.drafts.items.len);
    const open = ast.drafts.items[0];
    try testing.expect(open.is_random);
    try testing.expect(open.rule.palindrome);
    try testing.expectEqual(Note.E, open.rule.max_note);
    try testing.expectEqual(@as(u8, 0), open.rule.required_mask);

    const invis = ast.drafts.items[1];
    try testing.expect(invis.is_random);
    try testing.expect(!invis.rule.palindrome);
    try testing.expectEqual(Note.G, invis.rule.max_note);
    try testing.expectEqual(@as(u8, 1) << @intFromEnum(Note.G), invis.rule.required_mask);
    try testing.expectEqualStrings("Reveal", invis.reverse_name.?);

    const trans = ast.drafts.items[2];
    try testing.expect(trans.rule.palindrome);
    try testing.expectEqual(Note.C5, trans.rule.max_note);

    try expect_draft_error("draft Bad random palindrome reverse Unbad", "palindrome", 1);
    try expect_draft_error("draft Bad random up to E needs G", "above its 'up to' limit", 1);
    try expect_draft_error("draft Bad random up to C", "at least two notes", 1);
    try expect_draft_error("draft Bad random palindrome needs C, D, E", "at most 2 distinct pitches", 1);
    try expect_draft_error(
        \\draft Fix1(C, D, D, C)
        \\draft Fix2(D, C, C, D)
        \\draft Impossible random palindrome up to D
    , "cannot be satisfied", 3);
}
