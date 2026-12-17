const std = @import("std");
const ListWriter = @import("list_writer.zig").ListWriter;
const world = @import("world.zig");
const draft_mod = @import("draft.zig");
const EntityId = world.EntityId;
const RelationKind = world.RelationKind;

/// Bytecode instruction opcodes for the BeSpoke virtual machine (D-002).
pub const Opcode = enum(u8) {
    // --- Control Flow ---
    nop = 0x00,
    halt = 0x01,
    jump = 0x02, // operand: i16 offset
    jump_if_false = 0x03, // operand: i16 offset
    loop = 0x04, // operand: u16 offset
    call = 0x05, // operand: u16 target pc
    ret = 0x06,

    // --- Stack & Constants ---
    push_const = 0x10, // operand: u32 immediate value
    push_entity = 0x11, // operand: u32 EntityId
    push_relation = 0x12, // operand: u16 RelationKind
    pop = 0x13,
    dup = 0x14,
    /// First instruction of a cue handler whose body reads its arguments (P48-02, D-161).
    /// `VM.fire_cue` consumes it, pushing the handler's three arguments in the order the
    /// handler declares them and then its guard's eight bindings (0 for none), so they sit at
    /// stack indexes 0 to 10 beneath everything the body pushes. Reached any other way, it is
    /// an error: the arguments it stands for were never supplied.
    bind_cue_args = 0x15,
    /// Pushes a copy of stack entry `index` (operand: u8) of the running fiber: a handler
    /// argument (0 to 2) or a guard binding (3 to 10) placed by `bind_cue_args` (D-161).
    push_local = 0x16,

    // --- Arithmetic, Logic & Comparisons ---
    add = 0x20,
    sub = 0x21,
    mul = 0x22,
    div = 0x23,
    eq = 0x24,
    neq = 0x25,
    lt = 0x26,
    lte = 0x27,
    gt = 0x28,
    gte = 0x29,
    not = 0x2A,

    // --- Tabletop / Gameplay Primitives ---
    roll_dice = 0x2F, // operand: count: u8, sides: u8 (e.g. 2d6)

    // --- Relational Database Operations (D-003, D-007) ---
    /// Pops: object_or_val: u32, relation: u16, subject: u32. Operand: ttl_ticks: u32.
    remember = 0x30,
    /// Pops: [object_or_val: u32 if has_obj], relation: u16, subject: u32. Operand: has_obj: u8.
    forget = 0x31,
    /// Query whether a fact exists. Operand: wildcard_mask: u8 (bit 0: subj, bit 1: rel, bit 2: obj).
    /// Pops provided arguments, pushes 1 (true) or 0 (false).
    query_has = 0x32,
    /// Query a single property value. Pops: relation: u16, subject: u32. Pushes: value: u32.
    query_property = 0x33,
    /// Count facts matching a pattern (P44-02). Pops provided arguments per the mask.
    /// Operands: wildcard_mask: u8, threshold: u32. Pushes 1 when the count reaches it, else 0.
    query_count = 0x34,
    /// Sum the third slot of facts matching a pattern (P44-02). Pops provided arguments per
    /// the mask. Operands: wildcard_mask: u8, threshold: u32. Pushes 1 when the total reaches
    /// it, else 0. The pattern names one term to match and treats the third slot as points.
    query_points = 0x35,
    /// Compare a property's value with a number (P73-12, D-350). Pops the provided arguments per
    /// the mask (subject, then relation, always `0x03`). Operands: wildcard_mask: u8, flags: u8
    /// (bits 0 to 1: 0 `>=`, 1 `>`, 2 `<=`, 3 `<`; bit 2: compare as signed, for an axis),
    /// value: u32. Pushes 1 when the subject has a value and the comparison holds, else 0. A
    /// reader from 1.12 or earlier refuses the package (`InvalidOpcode`).
    /// Bit 3 (P74-08, D-359): the right side is another property, `Rep(A) >= Mask(B)`. Its
    /// subject and relation are popped first (pushed after the left's), `value` is 0, and bit 4
    /// says the right value is signed. Either side missing a value makes it 0. A reader from
    /// 1.13 or earlier refuses the flag (`InvalidOperand` in `validate`).
    query_compare = 0x36,

    // --- Temporal & Fiber Scheduling (D-004) ---
    /// Yields execution of the active fiber until the next tick.
    yield = 0x40,
    /// Pops: duration_ticks: u32. Suspends active fiber until current_tick + duration.
    wait_ticks = 0x41,
    /// Suspends active fiber until condition block at cond_pc evaluates to non-zero. Operand: cond_pc: u16.
    wait_until = 0x42,
    /// Pops: destination_wp: u16, entity: u32. Initiates spatial walk and suspends fiber until arrival (P3-02).
    walk_to = 0x43,
    /// Transitions simulation to target scene entity and emits the SceneTransition cue; fibers keep running (P12-01, D-139).
    /// Operand: target_scene: u32 (EntityId).
    transition_scene = 0x44,
    /// As `transition_scene`, naming the mark the player arrives on (P50-14, D-214).
    /// Operands: target_scene: u32, mark: u32 (both EntityId).
    transition_scene_at = 0x45,

    // --- Interruption Primitives (D-004) ---
    /// Preempts target entity's active routine, pushing an interrupt frame.
    /// Pops: target_entity: u32. Operand: handler_pc: u16.
    interrupt = 0x48,
    /// Restores the prior execution frame on the interrupt stack.
    resume_routine = 0x49,

    // --- Peripheral / Motor Signals (D-001) ---
    /// Emits a cue/command event to the peripheral bridge buffer.
    /// Operand: cue_id: u16, arg_count: u8. Pops arg_count values from stack.
    emit_cue = 0x50,

    // --- Musical Drafts (P22-01, D-029) ---
    /// Queues a weave for host re-dispatch; the caster is the executing fiber's owner.
    /// Pops: target: u32, draft: u32 (EntityIds). No operand.
    weave = 0x51,

    // --- Executable Dialogue Lifecycle (P32-30, D-046) ---
    /// Begins a scripted choice set for the executing fiber. No operand.
    choices_begin = 0x52,
    /// Appends one offered choice to the open set. Operands: text: u32, body_pc: u16.
    offer_choice = 0x53,
    /// Ends the set. Operand: end_pc: u16. Suspends the fiber when the set offered any choice.
    choices_end = 0x54,
    /// Appends one offered choice and its source-order inspector branch.
    /// Operands: text: u32, body_pc: u16, source_index: u8 (P27-02, D-058).
    offer_choice_inspected = 0x55,
    /// Records a pruned source-order branch and the first guard that rejected it.
    /// Operands: text: u32, source_index: u8, failure_text: u32 (P27-02, D-058).
    reject_choice = 0x56,
    /// Queues a cue for the host to fire after the tick (P50-26, D-223).
    /// Operands: cue name: u32 (EntityId), arg_count: u8 (1 to 3). Pops arg_count entities.
    fire_cue = 0x57,
    /// Queues a path for the host to select after the tick (P50-27, D-225).
    /// Operand: path name: u32 (EntityId).
    choose_path = 0x58,
    /// Queues a routine for the host to start after the tick, unless it is running (D-225).
    /// Operand: routine name: u32 (EntityId).
    start_routine = 0x59,
    /// Queues a duel for the host to start after the tick (P50-11, D-226).
    /// Pops: foe: u32, player: u32 (EntityIds). No operand.
    start_duel = 0x5A,
    /// Renders a `say` text with placeholders and pushes the line as an interned entity
    /// (P50-21, D-227). Operands: template: u32 (EntityId, each placeholder written `{}`),
    /// count: u8 (at most `MAX_TEXT_VALUES`), kinds: u8 (bit i set: value i is an entity, said
    /// by its display name; clear: a number). Pops `count` values, the first pushed first.
    format_text = 0x5B,
    /// Pushes how many facts match a pattern, for `{count ...}` (D-227). Operand: mask: u8,
    /// as `query_count`'s.
    count_facts = 0x5C,
    /// Queues the room the player watches, or none, for the host to set as the tick ends
    /// (P50-19, D-228). Operand: scene: u32 (EntityId; 0 stops watching).
    watch = 0x5D,
    /// Pushes 1 when two actors stand on one mark or on marks a walkway joins (P50-16, D-229).
    /// Pops: b: u32, a: u32 (EntityIds). No operand.
    query_near = 0x5E,
    /// Queues a declared branch world for the host to open as the tick ends (P50-13, D-235).
    /// Operand: branch: u32 (EntityId of the branch's name).
    open_branch = 0x5F,
    /// Sets a person or prop on a mark at once (P50-13, D-235). Operands: thing: u32, scene:
    /// u32, mark: u32 (EntityIds; the mark by its name, found in the scene when it runs).
    place = 0x60,
    /// Walks an actor to act on a target as a click does (P64-05, D-311). Pops: target: u32,
    /// actor: u32 (EntityIds). Pushes 0 when the target cannot be reached, 1 when the actor is
    /// already there, or the mark the walk ends on plus 2, and then waits for the walk.
    approach = 0x61,
    /// Whether an `approach` ended where it set out for (D-311). Pops: code: u32 (what
    /// `approach` pushed), target: u32, actor: u32. Pushes 1 or 0, and on 1 turns the two
    /// toward each other when the target is a person (D-284).
    arrived_to_act = 0x62,
    /// Transfers liquid between declared vessels. Pops target, then source (EntityIds).
    pour = 0x63,
    /// Queues a declared draft's 4-note motif for world audio playback (P69-02, D-328).
    /// Operand: draft: u32 (EntityId).
    echo_draft = 0x64,
    /// Queues a 4-note literal motif for world audio playback (P69-02, D-328).
    /// Operands: 4 note degree bytes (0..7 = C..C5).
    echo_notes = 0x65,
    /// `wait until` whose condition block uses jumps: `and` or `or` (P73-01, D-335).
    /// Operand: cond_pc: u16, as `wait_until`. A reader from 1.11 or earlier refuses it rather than load
    /// a wait its condition evaluator would never end.
    wait_until_jumps = 0x66,
    /// `forget Rel(_, X)` and `forget Rel(_)`: forgets the relation's facts for every subject
    /// (P74-02, D-354). Pops the object when the operand is 1, then the relation. Operand:
    /// has_obj: u8, 0 or 1. A new opcode rather than a `forget` flag, because a 1.x `forget` reads
    /// any nonzero flag as "has object" and would run the package wrongly instead of refusing it.
    forget_any = 0x6F,

    // --- Far forms (P74-04, D-355) ---
    // A program past 64 KiB, or with a branch past 32 KiB, compiles whole with these in place of
    // the near forms: each reads the same operands as its twin with the target widened to 32
    // bits. Inside a wait-condition block codegen keeps `jump` and `jump_if_false` near, so the
    // condition evaluator reads no far jump. A program that fits uses none, so its package stays
    // byte-identical, and a reader from 1.13 or earlier refuses a far package as invalid bytecode.
    /// As `wait_until`; operand: cond_pc: u32.
    wait_until_far = 0x67,
    /// As `wait_until_jumps`; operand: cond_pc: u32.
    wait_until_jumps_far = 0x68,
    /// As `interrupt`; operand: handler_pc: u32.
    interrupt_far = 0x69,
    /// As `offer_choice_inspected`; operands: text: u32, body_pc: u32, source_index: u8.
    offer_choice_inspected_far = 0x6A,
    /// As `choices_end`; operand: end_pc: u32.
    choices_end_far = 0x6B,
    /// As `jump`; operand: i32 offset.
    jump_far = 0x6C,
    /// As `jump_if_false`; operand: i32 offset.
    jump_if_false_far = 0x6D,
    /// As `loop`; operand: u32 offset.
    loop_far = 0x6E,

    /// `raise Rel(S) by A [scaled by X / N]` and `lower ...` (P74-07, D-358). Pops the scale
    /// numerator X, the amount A, the relation, and the subject. Operands: flags: u8 (bit 0
    /// lower, bit 1 A is signed, bit 2 X is signed; the rest zero), divisor N: u32, at least 1.
    /// Adds or takes A * X / N, rounded half away from zero, to the subject's value, which
    /// starts from 0 clamped into the relation's bound when missing, and stores the result
    /// clamped into the bound, or saturated at 0 and maxInt(u32) when there is none.
    adjust = 0x70,
    /// `ask Player "prompt" into Rel(S)` (P74-10, D-362). Pops the prompt text, the relation,
    /// and the subject; no operands. Opens the run's one ask as World facts, narrates the
    /// prompt, and suspends the fiber until a host answers with a typed line, which it stores
    /// as `Rel(S, #text:<answer>)`. While another fiber's ask is open it leaves the stack as
    /// it is and tries again next tick.
    ask = 0x71,
    /// `prompt "Body"` or `prompt "Heading": "Body"` before a choice set (P74-18, D-367). One
    /// flags byte: bit 0 set when a heading was pushed; every other bit must be clear. Pops the
    /// body, then the heading when there is one, and gives the set just begun its prompt.
    /// Emitted only after `choices_begin`, and only for a set that has a prompt.
    choice_prompt = 0x72,
    /// A choice whose text is filled in at run time (P74-20, D-369). Operands: u16 body pc, u8
    /// source index, u8 flags (bit 0: a bound value sits under the text; other bits refused).
    /// Pops the rendered text, then the bound value when flagged, and offers the choice; the
    /// bound value is pushed again when the choice is taken, for its body to read as a local.
    offer_choice_text = 0x73,
    /// `offer_choice_text` with a u32 body pc (P74-04).
    offer_choice_text_far = 0x74,
    /// The nth match of `Rel(S, v)` or `Rel(v, ...)` in declaration order (P74-20, D-369).
    /// Operands: u16 relation, u8 flags (bit 0: the variable is the object, else the subject;
    /// bit 1: no fixed argument is pushed; other bits refused). Pops the index, then the fixed
    /// argument unless bit 1, and pushes the match's value, or 0 when there are fewer matches.
    query_nth = 0x75,
    /// P74-21 (D-370): u16 relation, u8 flags (`PICK_*`), u16 weight relation (0 unless
    /// weighted). Pops the fixed argument (unless `PICK_NO_FIXED`), the target relation, and
    /// the target subject; writes one match drawn from the run's dice, or forgets the target
    /// when no match has weight.
    pick_into = 0x76,
    /// P74-23 (D-372): no operands. Pops a value stored as two's complement and pushes a text
    /// entity of it in decimal, `-5` or `3`, for a placeholder on a signed relation.
    format_signed = 0x77,
};

/// The most values one `say` text may name (D-227).
pub const MAX_TEXT_VALUES: u8 = 8;

/// The most bytecode one package holds (P74-04, D-355, amending D-189 point 2): 1 MiB. A
/// program up to `MAX_NEAR_BYTECODE_LEN` with every branch inside 32 KiB uses the near forms
/// alone; a larger one uses the far forms throughout.
pub const MAX_BYTECODE_LEN: usize = 1 << 20;
/// The ceiling of the near forms' 16-bit absolute PCs, and of every package through 1.13 (D-189).
/// `query_compare`'s flag bits past the operator (D-350; P74-08, D-359).
pub const COMPARE_SIGNED: u8 = 4;
pub const COMPARE_PROPERTY: u8 = 8;
pub const COMPARE_RIGHT_SIGNED: u8 = 16;
pub const COMPARE_FLAGS: u8 = 3 | COMPARE_SIGNED | COMPARE_PROPERTY | COMPARE_RIGHT_SIGNED;

/// `adjust`'s flag bits (P74-07, D-358).
pub const ADJUST_LOWER: u8 = 1;
pub const ADJUST_AMOUNT_SIGNED: u8 = 2;
pub const ADJUST_SCALE_SIGNED: u8 = 4;
pub const ADJUST_FLAGS: u8 = ADJUST_LOWER | ADJUST_AMOUNT_SIGNED | ADJUST_SCALE_SIGNED;

pub const MAX_NEAR_BYTECODE_LEN: usize = std.math.maxInt(u16);
/// Fixed slot capacity of `EmittedCue.args`.
pub const MAX_CUE_ARGS: u8 = 4;
/// `pick_into` flags (P74-21, D-370): the variable is the pattern's object; the pattern has no
/// other argument; a weight relation follows; its values are signed, so a negative one is 0.
pub const PICK_OBJECT: u8 = 1;
pub const PICK_NO_FIXED: u8 = 2;
pub const PICK_WEIGHTED: u8 = 4;
pub const PICK_WEIGHT_SIGNED: u8 = 8;
/// Stack places a handler that reads its locals starts with: three arguments and eight guard
/// bindings (D-161). An expanded choice's variable takes the next place (P74-20, D-369).
pub const CUE_LOCAL_SLOTS: u8 = 11;

pub const ValidationError = error{
    BytecodeTooLarge,
    InvalidOpcode,
    TruncatedBytecode,
    InvalidJumpTarget,
    InvalidOperand,
};

/// Decodes a raw byte into a known `Opcode` without risking enum UB on untrusted bytes.
pub fn decode_opcode(byte: u8) ?Opcode {
    return std.enums.fromInt(Opcode, byte);
}

fn take_u16(code: []const u8, pc: *usize) ValidationError!u16 {
    if (code.len - pc.* < 2) return error.TruncatedBytecode;
    const val = std.mem.readInt(u16, code[pc.*..][0..2], .little);
    pc.* += 2;
    return val;
}

fn take_i16(code: []const u8, pc: *usize) ValidationError!i16 {
    if (code.len - pc.* < 2) return error.TruncatedBytecode;
    const val = std.mem.readInt(i16, code[pc.*..][0..2], .little);
    pc.* += 2;
    return val;
}

fn take_u32(code: []const u8, pc: *usize) ValidationError!u32 {
    if (code.len - pc.* < 4) return error.TruncatedBytecode;
    const val = std.mem.readInt(u32, code[pc.*..][0..4], .little);
    pc.* += 4;
    return val;
}

fn take_i32(code: []const u8, pc: *usize) ValidationError!i32 {
    if (code.len - pc.* < 4) return error.TruncatedBytecode;
    const val = std.mem.readInt(i32, code[pc.*..][0..4], .little);
    pc.* += 4;
    return val;
}

fn skip_bytes(code: []const u8, pc: *usize, n: usize) ValidationError!void {
    if (code.len - pc.* < n) return error.TruncatedBytecode;
    pc.* += n;
}

/// Verifies instruction boundaries, opcodes, operand lengths, and jump targets across `code`.
pub fn validate(code: []const u8) ValidationError!void {
    if (code.len > MAX_BYTECODE_LEN) return error.BytecodeTooLarge;
    var pc: usize = 0;
    while (pc < code.len) {
        const op = decode_opcode(code[pc]) orelse return error.InvalidOpcode;
        pc += 1;
        switch (op) {
            .nop,
            .halt,
            .ret,
            .pop,
            .dup,
            .bind_cue_args,
            .add,
            .sub,
            .mul,
            .div,
            .eq,
            .neq,
            .lt,
            .lte,
            .gt,
            .gte,
            .not,
            .query_property,
            .format_signed,
            .yield,
            .wait_ticks,
            .walk_to,
            .resume_routine,
            .weave,
            .start_duel,
            .query_near,
            .choices_begin,
            .approach,
            .arrived_to_act,
            .pour,
            .ask,
            => {},
            .push_local, .forget, .query_has => try skip_bytes(code, &pc, 1),
            .push_relation => try skip_bytes(code, &pc, 2),
            .push_const, .push_entity, .remember, .transition_scene, .choose_path, .start_routine, .watch, .open_branch, .echo_draft => try skip_bytes(code, &pc, 4),
            .choice_prompt => {
                if (pc >= code.len) return error.TruncatedBytecode;
                if (code[pc] & ~@as(u8, 1) != 0) return error.InvalidOperand;
                pc += 1;
            },
            .echo_notes => {
                if (code.len - pc < draft_mod.DRAFT_LEN) return error.TruncatedBytecode;
                for (code[pc .. pc + draft_mod.DRAFT_LEN]) |b| {
                    if (b >= draft_mod.MAX_NOTES) return error.InvalidOperand;
                }
                pc += draft_mod.DRAFT_LEN;
            },
            .place => try skip_bytes(code, &pc, 12),
            .transition_scene_at => try skip_bytes(code, &pc, 8),
            .fire_cue => {
                try skip_bytes(code, &pc, 4);
                if (pc >= code.len) return error.TruncatedBytecode;
                const arg_count = code[pc];
                pc += 1;
                if (arg_count < 1 or arg_count > 3) return error.InvalidOperand;
            },
            .query_count, .query_points => try skip_bytes(code, &pc, 5),
            .query_compare => {
                try skip_bytes(code, &pc, 6);
                const flags = code[pc - 5];
                if (flags & ~COMPARE_FLAGS != 0) return error.InvalidOperand;
                // A signed right side needs a property there, and a property there takes no value.
                if (flags & COMPARE_PROPERTY == 0 and flags & COMPARE_RIGHT_SIGNED != 0) return error.InvalidOperand;
                if (flags & COMPARE_PROPERTY != 0 and std.mem.readInt(u32, code[pc - 4 ..][0..4], .little) != 0) return error.InvalidOperand;
            },
            .count_facts => try skip_bytes(code, &pc, 1),
            .adjust => {
                try skip_bytes(code, &pc, 5);
                if (code[pc - 5] & ~ADJUST_FLAGS != 0) return error.InvalidOperand;
                if (std.mem.readInt(u32, code[pc - 4 ..][0..4], .little) == 0) return error.InvalidOperand;
            },
            .forget_any => {
                if (pc >= code.len) return error.TruncatedBytecode;
                if (code[pc] > 1) return error.InvalidOperand;
                pc += 1;
            },
            .format_text => {
                try skip_bytes(code, &pc, 4);
                if (code.len - pc < 2) return error.TruncatedBytecode;
                if (code[pc] > MAX_TEXT_VALUES) return error.InvalidOperand;
                pc += 2;
            },
            .roll_dice => {
                if (code.len - pc < 2) return error.TruncatedBytecode;
                const count = code[pc];
                const sides = code[pc + 1];
                pc += 2;
                if (count > 0 and sides == 0) return error.InvalidOperand;
            },
            .jump, .jump_if_false => {
                const offset = try take_i16(code, &pc);
                if (offset == std.math.minInt(i16)) return error.InvalidJumpTarget;
                const target = @as(isize, @intCast(pc)) + @as(isize, offset);
                if (target < 0 or target > @as(isize, @intCast(code.len))) return error.InvalidJumpTarget;
            },
            .jump_far, .jump_if_false_far => {
                const offset = try take_i32(code, &pc);
                const target = @as(i64, @intCast(pc)) + offset;
                if (target < 0 or target > @as(i64, @intCast(code.len))) return error.InvalidJumpTarget;
            },
            .loop => {
                const offset = try take_u16(code, &pc);
                if (offset > pc) return error.InvalidJumpTarget;
            },
            .loop_far => {
                const offset = try take_u32(code, &pc);
                if (offset > pc) return error.InvalidJumpTarget;
            },
            .call, .wait_until, .wait_until_jumps, .interrupt => {
                const target = try take_u16(code, &pc);
                if (target >= code.len) return error.InvalidJumpTarget;
            },
            .wait_until_far, .wait_until_jumps_far, .interrupt_far => {
                const target = try take_u32(code, &pc);
                if (target >= code.len) return error.InvalidJumpTarget;
            },
            .emit_cue => {
                _ = try take_u16(code, &pc);
                if (pc >= code.len) return error.TruncatedBytecode;
                const arg_count = code[pc];
                pc += 1;
                if (arg_count > MAX_CUE_ARGS) return error.InvalidOperand;
            },
            .offer_choice => {
                try skip_bytes(code, &pc, 4);
                const body_pc = try take_u16(code, &pc);
                if (body_pc > code.len) return error.InvalidJumpTarget;
            },
            .choices_end => {
                const end_pc = try take_u16(code, &pc);
                if (end_pc > code.len) return error.InvalidJumpTarget;
            },
            .choices_end_far => {
                const end_pc = try take_u32(code, &pc);
                if (end_pc > code.len) return error.InvalidJumpTarget;
            },
            .offer_choice_inspected => {
                try skip_bytes(code, &pc, 4);
                const body_pc = try take_u16(code, &pc);
                if (body_pc > code.len) return error.InvalidJumpTarget;
                try skip_bytes(code, &pc, 1);
            },
            .offer_choice_inspected_far => {
                try skip_bytes(code, &pc, 4);
                const body_pc = try take_u32(code, &pc);
                if (body_pc > code.len) return error.InvalidJumpTarget;
                try skip_bytes(code, &pc, 1);
            },
            .reject_choice => try skip_bytes(code, &pc, 9),
            .offer_choice_text, .offer_choice_text_far => {
                const body_pc: usize = if (op == .offer_choice_text) try take_u16(code, &pc) else try take_u32(code, &pc);
                if (body_pc > code.len) return error.InvalidJumpTarget;
                try skip_bytes(code, &pc, 1);
                if (pc >= code.len) return error.TruncatedBytecode;
                if (code[pc] & ~@as(u8, 1) != 0) return error.InvalidOperand;
                pc += 1;
            },
            .query_nth => {
                try skip_bytes(code, &pc, 2);
                if (pc >= code.len) return error.TruncatedBytecode;
                if (code[pc] & ~@as(u8, 3) != 0) return error.InvalidOperand;
                pc += 1;
            },
            .pick_into => {
                try skip_bytes(code, &pc, 2);
                if (pc + 3 > code.len) return error.TruncatedBytecode;
                const flags = code[pc];
                const weight = std.mem.readInt(u16, code[pc + 1 ..][0..2], .little);
                if (flags & ~@as(u8, 15) != 0) return error.InvalidOperand;
                // A weight relation comes with the weighted flag and only then, and signed
                // weights only with a weight.
                if ((flags & PICK_WEIGHTED != 0) != (weight != 0)) return error.InvalidOperand;
                if (flags & PICK_WEIGHT_SIGNED != 0 and flags & PICK_WEIGHTED == 0) return error.InvalidOperand;
                pc += 3;
            },
        }
    }
}

/// A compiled container of bytecode instructions and constant data.
pub const BytecodeChunk = struct {
    code: std.array_list.Managed(u8),
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) BytecodeChunk {
        return BytecodeChunk{
            .code = std.array_list.Managed(u8).init(allocator),
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *BytecodeChunk) void {
        self.code.deinit();
    }

    pub fn count(self: *const BytecodeChunk) usize {
        return self.code.items.len;
    }

    pub fn emit_op(self: *BytecodeChunk, op: Opcode) !usize {
        const pc = self.code.items.len;
        try self.code.append(@intFromEnum(op));
        return pc;
    }

    pub fn emit_u8(self: *BytecodeChunk, val: u8) !void {
        try self.code.append(val);
    }

    pub fn emit_u16(self: *BytecodeChunk, val: u16) !void {
        var lw1 = ListWriter.init(&self.code);
        try lw1.writer.writeInt(u16, val, .little);
    }

    pub fn emit_i16(self: *BytecodeChunk, val: i16) !void {
        var lw2 = ListWriter.init(&self.code);
        try lw2.writer.writeInt(i16, val, .little);
    }

    pub fn emit_u32(self: *BytecodeChunk, val: u32) !void {
        var lw3 = ListWriter.init(&self.code);
        try lw3.writer.writeInt(u32, val, .little);
    }

    // Convenience emitters
    pub fn emit_push_const(self: *BytecodeChunk, val: u32) !void {
        _ = try self.emit_op(.push_const);
        try self.emit_u32(val);
    }

    pub fn emit_push_entity(self: *BytecodeChunk, entity: EntityId) !void {
        _ = try self.emit_op(.push_entity);
        try self.emit_u32(entity.to_int());
    }

    pub fn emit_push_local(self: *BytecodeChunk, index: u8) !void {
        _ = try self.emit_op(.push_local);
        try self.emit_u8(index);
    }

    pub fn emit_push_relation(self: *BytecodeChunk, relation: RelationKind) !void {
        _ = try self.emit_op(.push_relation);
        try self.emit_u16(relation.to_int());
    }

    /// Emits a count or points threshold over the facts a pattern matches (P44-02).
    pub fn emit_query_aggregate(self: *BytecodeChunk, op: Opcode, mask: u8, threshold: u32) !void {
        std.debug.assert(op == .query_count or op == .query_points);
        _ = try self.emit_op(op);
        try self.emit_u8(mask);
        try self.emit_u32(threshold);
    }

    /// Emits `query_compare` (P73-12, D-350); `op` is 0 to 3 as the opcode documents.
    pub fn emit_query_compare(self: *BytecodeChunk, mask: u8, op: u8, signed: bool, value: u32) !void {
        _ = try self.emit_op(.query_compare);
        try self.emit_u8(mask);
        try self.emit_u8(op | (if (signed) COMPARE_SIGNED else 0));
        try self.emit_u32(value);
    }

    /// `query_compare` with a property on the right (P74-08, D-359): both sides' subjects and
    /// relations are already pushed, the left's first.
    pub fn emit_query_compare_property(self: *BytecodeChunk, op: u8, left_signed: bool, right_signed: bool) !void {
        _ = try self.emit_op(.query_compare);
        try self.emit_u8(0x03);
        try self.emit_u8(op | COMPARE_PROPERTY | (if (left_signed) COMPARE_SIGNED else 0) | (if (right_signed) COMPARE_RIGHT_SIGNED else 0));
        try self.emit_u32(0);
    }

    pub fn emit_jump(self: *BytecodeChunk, op: Opcode, offset: i16) !void {
        _ = try self.emit_op(op);
        try self.emit_i16(offset);
    }

    pub fn emit_remember(self: *BytecodeChunk, ttl_ticks: u32) !void {
        _ = try self.emit_op(.remember);
        try self.emit_u32(ttl_ticks);
    }

    pub fn emit_wait_ticks(self: *BytecodeChunk, ticks: u32) !void {
        try self.emit_push_const(ticks);
        _ = try self.emit_op(.wait_ticks);
    }

    pub fn emit_walk_to(self: *BytecodeChunk, entity: EntityId, dest: u16) !void {
        try self.emit_push_entity(entity);
        try self.emit_push_const(dest);
        _ = try self.emit_op(.walk_to);
    }

    /// `adjust` (P74-07, D-358): the subject, relation, amount, and scale are already pushed.
    pub fn emit_adjust(self: *BytecodeChunk, flags: u8, divisor: u32) !void {
        std.debug.assert(flags & ~ADJUST_FLAGS == 0 and divisor > 0);
        _ = try self.emit_op(.adjust);
        try self.emit_u8(flags);
        try self.emit_u32(divisor);
    }

    pub fn emit_roll_dice(self: *BytecodeChunk, count_val: u8, sides: u8) !void {
        _ = try self.emit_op(.roll_dice);
        try self.emit_u8(count_val);
        try self.emit_u8(sides);
    }

    /// `format_text` for a `say` line with placeholders (D-227).
    pub fn emit_format_text(self: *BytecodeChunk, template: EntityId, value_count: u8, kinds: u8) !void {
        _ = try self.emit_op(.format_text);
        try self.emit_u32(template.to_int());
        try self.emit_u8(value_count);
        try self.emit_u8(kinds);
    }

    /// `choose path <Name>` or `start <Routine>` (D-225): the name as an interned entity.
    pub fn emit_named(self: *BytecodeChunk, op: Opcode, name: EntityId) !void {
        _ = try self.emit_op(op);
        try self.emit_u32(name.to_int());
    }

    /// `fire <Cue>(...)` (D-223): the arguments are already pushed, actor first.
    pub fn emit_fire_cue(self: *BytecodeChunk, cue: EntityId, arg_count: u8) !void {
        _ = try self.emit_op(.fire_cue);
        try self.emit_u32(cue.to_int());
        try self.emit_u8(arg_count);
    }

    pub fn emit_weave(self: *BytecodeChunk, draft: EntityId, target: EntityId) !void {
        try self.emit_push_entity(draft);
        try self.emit_push_entity(target);
        _ = try self.emit_op(.weave);
    }

    pub fn emit_echo_draft(self: *BytecodeChunk, draft: EntityId) !void {
        _ = try self.emit_op(.echo_draft);
        try self.emit_u32(draft.to_int());
    }

    pub fn emit_echo_notes(self: *BytecodeChunk, notes: [draft_mod.DRAFT_LEN]u8) !void {
        _ = try self.emit_op(.echo_notes);
        for (notes) |b| try self.emit_u8(b);
    }

    pub fn emit_transition_scene(self: *BytecodeChunk, scene_id: EntityId) !void {
        _ = try self.emit_op(.transition_scene);
        try self.emit_u32(scene_id.to_int());
    }

    /// `place <Thing> at <Scene> <Mark>` (D-235).
    pub fn emit_place(self: *BytecodeChunk, thing: EntityId, scene: EntityId, mark: EntityId) !void {
        _ = try self.emit_op(.place);
        try self.emit_u32(thing.to_int());
        try self.emit_u32(scene.to_int());
        try self.emit_u32(mark.to_int());
    }

    pub fn emit_transition_scene_at(self: *BytecodeChunk, scene_id: EntityId, mark: EntityId) !void {
        _ = try self.emit_op(.transition_scene_at);
        try self.emit_u32(scene_id.to_int());
        try self.emit_u32(mark.to_int());
    }

    /// Returns the opcode pc; the u16 body operand sits at `pc + 5` for patching.
    pub fn emit_offer_choice(self: *BytecodeChunk, text: EntityId, body_pc: u16) !usize {
        const pc = try self.emit_op(.offer_choice);
        try self.emit_u32(text.to_int());
        try self.emit_u16(body_pc);
        return pc;
    }

    /// Returns the opcode pc; the u16 body operand sits at `pc + 5` for patching.
    pub fn emit_offer_choice_inspected(self: *BytecodeChunk, text: EntityId, body_pc: u16, source_index: u8) !usize {
        const pc = try self.emit_op(.offer_choice_inspected);
        try self.emit_u32(text.to_int());
        try self.emit_u16(body_pc);
        try self.emit_u8(source_index);
        return pc;
    }

    pub fn emit_reject_choice(self: *BytecodeChunk, text: EntityId, source_index: u8, failure_text: EntityId) !void {
        _ = try self.emit_op(.reject_choice);
        try self.emit_u32(text.to_int());
        try self.emit_u8(source_index);
        try self.emit_u32(failure_text.to_int());
    }

    /// Returns the opcode pc; the u16 end operand sits at `pc + 1` for patching.
    pub fn emit_choices_end(self: *BytecodeChunk, end_pc: u16) !usize {
        const pc = try self.emit_op(.choices_end);
        try self.emit_u16(end_pc);
        return pc;
    }
};

test "bytecode chunk emission and opcode reading" {
    const testing = std.testing;
    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    _ = try chunk.emit_op(.nop);
    try chunk.emit_push_const(42);
    try chunk.emit_push_entity(EntityId.from_int(101));
    try chunk.emit_push_relation(RelationKind.from_int(7));
    try chunk.emit_remember(120);
    try chunk.emit_transition_scene(EntityId.from_int(202));
    _ = try chunk.emit_op(.halt);

    const bytes = chunk.code.items;
    try testing.expectEqual(@as(u8, @intFromEnum(Opcode.nop)), bytes[0]);
    try testing.expectEqual(@as(u8, @intFromEnum(Opcode.push_const)), bytes[1]);
    const const_val = std.mem.readInt(u32, bytes[2..6], .little);
    try testing.expectEqual(@as(u32, 42), const_val);

    try testing.expectEqual(@as(u8, @intFromEnum(Opcode.push_entity)), bytes[6]);
    const entity_val = std.mem.readInt(u32, bytes[7..11], .little);
    try testing.expectEqual(@as(u32, 101), entity_val);

    // Verify transition_scene opcode and payload
    // remember is at byte 14 (op 0x30, 4 bytes payload -> 14..19)
    // transition_scene is at byte 19: opcode 0x44, 4 bytes payload 202
    try testing.expectEqual(@as(u8, @intFromEnum(Opcode.transition_scene)), bytes[19]);
    const scene_val = std.mem.readInt(u32, bytes[20..24], .little);
    try testing.expectEqual(@as(u32, 202), scene_val);
    try validate(bytes);
}

test "D-350: validate reads query_compare as mask, flags, and a u32 value, with flags 0 to 7" {
    const testing = std.testing;
    const op = @intFromEnum(Opcode.query_compare);
    try validate(&.{ op, 0x03, 0x00, 0, 0, 0, 0 });
    try validate(&.{ op, 0x03, 0x07, 0xFD, 0xFF, 0xFF, 0xFF });
    // Bit 3 is P74-08's property on the right (D-359), so a literal beside it is refused.
    try testing.expectError(error.InvalidOperand, validate(&.{ op, 0x03, 0x08, 1, 0, 0, 0 }));
    try testing.expectError(error.InvalidOperand, validate(&.{ op, 0x03, 0x20, 0, 0, 0, 0 }));
    try testing.expectError(error.TruncatedBytecode, validate(&.{ op, 0x03, 0x00, 0, 0 }));
}

test "bytecode validate rejects malformed opcodes, operands, jumps, and oversize chunks" {
    const testing = std.testing;
    try testing.expectError(error.InvalidOpcode, validate(&.{0xFF}));
    try testing.expectError(error.TruncatedBytecode, validate(&.{ @intFromEnum(Opcode.push_const), 1, 2 }));
    try testing.expectError(error.InvalidOperand, validate(&.{ @intFromEnum(Opcode.emit_cue), 2, 0, 5 }));
    try testing.expectError(error.InvalidOperand, validate(&.{ @intFromEnum(Opcode.roll_dice), 2, 0 }));
    try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(Opcode.jump), 0x00, 0x80 })); // minInt(i16)
    try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(Opcode.jump), 0xF0, 0xFF })); // underflow
    try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(Opcode.jump), 0x10, 0x00 })); // past end
    try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(Opcode.loop), 0x10, 0x00 })); // underflow
    try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(Opcode.wait_until), 0x10, 0x00 }));
    try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(Opcode.offer_choice), 0, 0, 0, 0, 0x10, 0x00 }));
    try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(Opcode.choices_end), 0x10, 0x00 }));

    const huge = try testing.allocator.alloc(u8, MAX_BYTECODE_LEN + 1);
    defer testing.allocator.free(huge);
    @memset(huge, @intFromEnum(Opcode.nop));
    try testing.expectError(error.BytecodeTooLarge, validate(huge));
}

test "P74-02: validate reads forget_any's has-object byte and refuses any value past 1" {
    const testing = std.testing;
    const op = @intFromEnum(Opcode.forget_any);
    try testing.expectEqual(@as(u8, 0x6F), op);
    try validate(&.{ op, 0, @intFromEnum(Opcode.ret) });
    try validate(&.{ op, 1, @intFromEnum(Opcode.ret) });
    try testing.expectError(error.InvalidOperand, validate(&.{ op, 2, @intFromEnum(Opcode.ret) }));
    try testing.expectError(error.TruncatedBytecode, validate(&.{op}));
}

test "P74-08: validate reads query_compare's property bits" {
    const testing = std.testing;
    const op = @intFromEnum(Opcode.query_compare);
    const ret = @intFromEnum(Opcode.ret);
    try validate(&.{ op, 3, 7, 5, 0, 0, 0, ret });
    try validate(&.{ op, 3, 0x1F, 0, 0, 0, 0, ret });
    try validate(&.{ op, 3, 0x0A, 0, 0, 0, 0, ret });
    // A signed right side with no property there, a value beside a property, an unknown bit.
    try testing.expectError(error.InvalidOperand, validate(&.{ op, 3, 0x10, 0, 0, 0, 0, ret }));
    try testing.expectError(error.InvalidOperand, validate(&.{ op, 3, 0x08, 1, 0, 0, 0, ret }));
    try testing.expectError(error.InvalidOperand, validate(&.{ op, 3, 0x20, 0, 0, 0, 0, ret }));
}

test "P74-07: validate reads adjust's flags and divisor, refusing unknown bits and a zero divisor" {
    const testing = std.testing;
    const op = @intFromEnum(Opcode.adjust);
    const ret = @intFromEnum(Opcode.ret);
    try testing.expectEqual(@as(u8, 0x70), op);
    try validate(&.{ op, 0, 1, 0, 0, 0, ret });
    try validate(&.{ op, 7, 4, 0, 0, 0, ret });
    try testing.expectError(error.InvalidOperand, validate(&.{ op, 8, 1, 0, 0, 0, ret }));
    try testing.expectError(error.InvalidOperand, validate(&.{ op, 0, 0, 0, 0, 0, ret }));
    try testing.expectError(error.TruncatedBytecode, validate(&.{ op, 0, 1, 0 }));
}

test "P74-20: offer_choice_text and query_nth validate their operands" {
    const testing = std.testing;
    const ret = @intFromEnum(Opcode.ret);
    const text = @intFromEnum(Opcode.offer_choice_text);
    const far = @intFromEnum(Opcode.offer_choice_text_far);
    const nth = @intFromEnum(Opcode.query_nth);
    try testing.expectEqual(@as(u8, 0x73), text);
    try testing.expectEqual(@as(u8, 0x74), far);
    try testing.expectEqual(@as(u8, 0x75), nth);
    try validate(&.{ text, 5, 0, 0, 1, ret });
    try testing.expectError(error.InvalidJumpTarget, validate(&.{ text, 7, 0, 0, 1, ret }));
    try testing.expectError(error.InvalidOperand, validate(&.{ text, 5, 0, 0, 2, ret }));
    try validate(&.{ far, 7, 0, 0, 0, 0, 0, ret });
    try testing.expectError(error.TruncatedBytecode, validate(&.{ far, 5, 0, 0, 0, 0 }));
    try validate(&.{ nth, 1, 0, 3, ret });
    try testing.expectError(error.InvalidOperand, validate(&.{ nth, 1, 0, 4, ret }));
}

test "P74-23: format_signed is 0x77 and takes no operands" {
    const testing = std.testing;
    const op = @intFromEnum(Opcode.format_signed);
    try testing.expectEqual(@as(u8, 0x77), op);
    try validate(&.{ op, @intFromEnum(Opcode.ret) });
}

test "P74-21: pick_into is 0x76 and ties its weight relation to its weighted flag" {
    const testing = std.testing;
    const ret = @intFromEnum(Opcode.ret);
    const pick = @intFromEnum(Opcode.pick_into);
    try testing.expectEqual(@as(u8, 0x76), pick);
    try validate(&.{ pick, 1, 0, 3, 0, 0, ret });
    try validate(&.{ pick, 1, 0, 4 | 8, 2, 0, ret });
    try testing.expectError(error.InvalidOperand, validate(&.{ pick, 1, 0, 16, 0, 0, ret }));
    try testing.expectError(error.InvalidOperand, validate(&.{ pick, 1, 0, 4, 0, 0, ret }));
    try testing.expectError(error.InvalidOperand, validate(&.{ pick, 1, 0, 0, 2, 0, ret }));
    try testing.expectError(error.InvalidOperand, validate(&.{ pick, 1, 0, 8, 0, 0, ret }));
    try testing.expectError(error.TruncatedBytecode, validate(&.{ pick, 1, 0, 4, 2 }));
}

test "P74-18: choice_prompt is 0x72 and takes one flags byte with bit 0 only" {
    const testing = std.testing;
    const op = @intFromEnum(Opcode.choice_prompt);
    const ret = @intFromEnum(Opcode.ret);
    try testing.expectEqual(@as(u8, 0x72), op);
    try validate(&.{ op, 0, ret });
    try validate(&.{ op, 1, ret });
    try testing.expectError(error.InvalidOperand, validate(&.{ op, 2, ret }));
    try testing.expectError(error.TruncatedBytecode, validate(&.{op}));
}

test "P74-10: ask is 0x71 and takes no operands" {
    const testing = std.testing;
    const op = @intFromEnum(Opcode.ask);
    try testing.expectEqual(@as(u8, 0x71), op);
    try validate(&.{ op, @intFromEnum(Opcode.ret) });
    try validate(&.{op});
}

test "P74-04: validate reads the far forms' 32-bit targets and checks each against the code" {
    const testing = std.testing;
    const ret = @intFromEnum(Opcode.ret);
    // Numbered 0x67 to 0x6E, in the order Q-040 lists them.
    try testing.expectEqual(@as(u8, 0x67), @intFromEnum(Opcode.wait_until_far));
    try testing.expectEqual(@as(u8, 0x6E), @intFromEnum(Opcode.loop_far));
    for ([_]Opcode{ .wait_until_far, .wait_until_jumps_far, .interrupt_far }) |op| {
        try validate(&.{ @intFromEnum(op), 5, 0, 0, 0, ret });
        try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(op), 6, 0, 0, 0, ret }));
        try testing.expectError(error.TruncatedBytecode, validate(&.{ @intFromEnum(op), 5, 0 }));
    }
    // choices_end_far may point just past the code, as its near twin may.
    try validate(&.{ @intFromEnum(Opcode.choices_end_far), 5, 0, 0, 0 });
    try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(Opcode.choices_end_far), 6, 0, 0, 0 }));
    const offer = @intFromEnum(Opcode.offer_choice_inspected_far);
    try validate(&.{ offer, 1, 0, 0, 0, 10, 0, 0, 0, 2 });
    try testing.expectError(error.InvalidJumpTarget, validate(&.{ offer, 1, 0, 0, 0, 11, 0, 0, 0, 2 }));
    try testing.expectError(error.TruncatedBytecode, validate(&.{ offer, 1, 0, 0, 0, 9, 0, 0, 0 }));
    // Relative jumps: forward to the end, backward to the start, and one byte past either.
    for ([_]Opcode{ .jump_far, .jump_if_false_far }) |op| {
        try validate(&.{ @intFromEnum(op), 0, 0, 0, 0 });
        try validate(&.{ @intFromEnum(op), 0xFB, 0xFF, 0xFF, 0xFF });
        try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(op), 1, 0, 0, 0 }));
        try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(op), 0xFA, 0xFF, 0xFF, 0xFF }));
    }
    try validate(&.{ @intFromEnum(Opcode.loop_far), 5, 0, 0, 0 });
    try testing.expectError(error.InvalidJumpTarget, validate(&.{ @intFromEnum(Opcode.loop_far), 6, 0, 0, 0 }));
}

test "D-335: validate reads wait_until_jumps as wait_until: a u16 operand" {
    const testing = std.testing;
    const op = @intFromEnum(Opcode.wait_until_jumps);
    try testing.expectEqual(@as(u8, 0x66), op);
    try validate(&.{ op, 3, 0, @intFromEnum(Opcode.ret) });
    try testing.expectError(error.TruncatedBytecode, validate(&.{ op, 3 }));
}

test "P69-02: validate accepts echo_draft/echo_notes and rejects out-of-range notes or truncated payloads" {
    const testing = std.testing;
    var chunk = BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    try chunk.emit_echo_draft(EntityId.from_int(7));
    try chunk.emit_echo_notes(.{ 0, 2, 4, 7 });
    try validate(chunk.code.items);

    try testing.expectError(error.TruncatedBytecode, validate(&.{ @intFromEnum(Opcode.echo_draft), 1, 2 }));
    try testing.expectError(error.TruncatedBytecode, validate(&.{ @intFromEnum(Opcode.echo_notes), 0, 2, 4 }));
    try testing.expectError(error.InvalidOperand, validate(&.{ @intFromEnum(Opcode.echo_notes), 0, 2, 8, 7 }));
}
