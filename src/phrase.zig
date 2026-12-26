//! The sentences the engine writes for a player, as whole templates (P48-09, D-163, D-179).
//!
//! Each phrase has a key a script names (`phrase HintRoom: "Seek the {room}."`), English text,
//! and the placeholders it may use. The engine fills placeholders with display names and never
//! builds a sentence from fragments, so a translation can reorder words or decline a noun.
//! Overrides are program data on the World, like value bounds: the package carries them and a
//! save does not. The window's own chrome (developer keys and notices) is not here (D-179); the
//! game menu is (D-384).
const std = @import("std");
const world_mod = @import("world.zig");
const World = world_mod.World;

pub const Key = enum {
    hint_room,
    hint_thing,
    hint_fact,
    hint_state,
    unknown_word,
    not_understood,
    not_here,
    which_do_you_mean,
    choice_item,
    choice_join,
    choice_join_last,
    nothing_happens,
    cannot_get_there,
    appeal_unknown_value,
    appeal_nobody,
    narrate_walk,
    narrate_look,
    narrate_talk,
    narrate_take,
    narrate_use,
    narrate_use_on,
    arrive_scene,
    walking_to,
    someone,
    player_fallback,
    thing_fallback,
    spell_power,
    spell_element,
    spell_form,
    spell_step_back,
    spell_no_words,
    spell_fizzles,
    spell_unlearned,
    spell_word_unknown,
    spell_combine_how,
    hands_off,
    game_over_prompt,
    game_over_prompt_no_saves,
    no_undo,
    undone,
    game_saved,
    game_restored,
    no_saved_game,
    save_refused,
    save_branched,
    ask_too_long,
    ask_plain_text,
    save_failed,
    menu_title,
    menu_resume,
    menu_save,
    menu_load,
    menu_restart,
    menu_sound,
    menu_sound_on,
    menu_sound_off,
    menu_music,
    menu_effects,
    menu_help,
    menu_quit,
    menu_back,
    menu_start,
    menu_continue,
    menu_undo,
    menu_ended,
    menu_restart_ask,
    menu_save_over,
    menu_slot_empty,
    menu_slot_damaged,
    menu_played,
    menu_turns,
    menu_help_text,
    help_walk,
    help_click,
    help_verb,
    help_type,
    help_typed,
    help_choose,
    help_log,
    help_menu,
    help_tap,
    touch_continue,
    touch_type,
    touch_send,
    touch_hint,
};

pub const Entry = struct {
    /// What a script writes after `phrase`.
    name: []const u8,
    english: []const u8,
    /// The placeholders the engine fills for this phrase; an override may use any of them,
    /// in any order, and no others.
    slots: []const []const u8 = &.{},
};

/// One entry per key, in `Key` order. The English text is exactly what the engine wrote before
/// templates, so no golden moved (D-179).
pub const ENTRIES = [_]Entry{
    .{ .name = "HintRoom", .english = "Look in the {room}.", .slots = &.{"room"} },
    .{ .name = "HintThing", .english = "You need the {thing}.", .slots = &.{"thing"} },
    .{ .name = "HintFact", .english = "You need {relation}({subject}, {object}).", .slots = &.{ "relation", "subject", "object" } },
    .{ .name = "HintState", .english = "You need {relation}({subject}).", .slots = &.{ "relation", "subject" } },
    .{ .name = "UnknownWord", .english = "I don't know the word \"{word}\".", .slots = &.{"word"} },
    .{ .name = "NotUnderstood", .english = "I don't understand that." },
    .{ .name = "NotHere", .english = "You don't see that here." },
    .{ .name = "WhichDoYouMean", .english = "Which do you mean: {choices}?", .slots = &.{"choices"} },
    .{ .name = "ChoiceItem", .english = "the {thing}", .slots = &.{"thing"} },
    .{ .name = "ChoiceJoin", .english = ", " },
    .{ .name = "ChoiceJoinLast", .english = " or " },
    .{ .name = "NothingHappens", .english = "Nothing happens." },
    .{ .name = "CannotGetThere", .english = "You can't get there from here." },
    .{ .name = "AppealUnknownValue", .english = "You don't know what moves them." },
    .{ .name = "AppealNobody", .english = "Nobody here would be moved by that." },
    .{ .name = "NarrateWalk", .english = "{actor} walks to {target}.", .slots = &.{ "actor", "target" } },
    .{ .name = "NarrateLook", .english = "{actor} looks at {target}.", .slots = &.{ "actor", "target" } },
    .{ .name = "NarrateTalk", .english = "{actor} talks to {target}.", .slots = &.{ "actor", "target" } },
    .{ .name = "NarrateTake", .english = "{actor} takes {target}.", .slots = &.{ "actor", "target" } },
    .{ .name = "NarrateUse", .english = "{actor} uses {target}.", .slots = &.{ "actor", "target" } },
    .{ .name = "NarrateUseOn", .english = "{actor} uses {thing} on {target}.", .slots = &.{ "actor", "thing", "target" } },
    .{ .name = "ArriveScene", .english = "{scene}.", .slots = &.{"scene"} },
    .{ .name = "WalkingTo", .english = "Walking to {mark}...", .slots = &.{"mark"} },
    .{ .name = "Someone", .english = "Someone" },
    .{ .name = "PlayerFallback", .english = "You" },
    .{ .name = "ThingFallback", .english = "it" },
    // The spellbook's word menu and typed casts (D-231).
    .{ .name = "SpellPower", .english = "Choose a power word." },
    .{ .name = "SpellElement", .english = "{power}, then an element word.", .slots = &.{"power"} },
    .{ .name = "SpellForm", .english = "{power} and {element}, then a form word.", .slots = &.{ "power", "element" } },
    .{ .name = "SpellStepBack", .english = "Step back." },
    .{ .name = "SpellNoWords", .english = "{caster} knows no words for that yet.", .slots = &.{"caster"} },
    .{ .name = "SpellFizzles", .english = "{power}, {element}, {form}: no spell answers.", .slots = &.{ "power", "element", "form" } },
    .{ .name = "SpellUnlearned", .english = "{caster} does not know the words for {spell}.", .slots = &.{ "caster", "spell" } },
    .{ .name = "SpellWordUnknown", .english = "{caster} does not know the word {word}.", .slots = &.{ "caster", "word" } },
    .{ .name = "SpellCombineHow", .english = "Combine a power, an element, and a form word." },
    // `hands off` and `game over` (P59-04, P59-05, D-274, D-275).
    .{ .name = "HandsOff", .english = "Not now; watch." },
    .{ .name = "GameOverPrompt", .english = "Would you like to RESTART, RESTORE a saved game, or UNDO your last move?" },
    .{ .name = "GameOverPromptNoSaves", .english = "Would you like to RESTART, or UNDO your last move?" },
    .{ .name = "NoUndo", .english = "There is no move to undo." },
    .{ .name = "Undone", .english = "[Previous turn undone.]" },
    // Browser saves, typed SAVE and RESTORE (P59-07, D-277).
    .{ .name = "GameSaved", .english = "[Game saved.]" },
    .{ .name = "GameRestored", .english = "[Game restored.]" },
    .{ .name = "NoSavedGame", .english = "There is no saved game to restore." },
    .{ .name = "SaveRefused", .english = "That saved game cannot be restored here." },
    .{ .name = "SaveBranched", .english = "Not while time is branched." },
    // An `ask` refusing a typed answer, which then asks again (P74-10, D-362).
    .{ .name = "AskTooLong", .english = "Use at most 24 characters." },
    .{ .name = "AskPlainText", .english = "Use letters, numbers, spaces, and plain punctuation." },
    // The game menu (P76-02, D-384). An entry whose phrase has no text is left out of the menu.
    .{ .name = "SaveFailed", .english = "The game could not be saved." },
    .{ .name = "MenuTitle", .english = "Paused" },
    .{ .name = "MenuResume", .english = "Resume" },
    .{ .name = "MenuSave", .english = "Save" },
    .{ .name = "MenuLoad", .english = "Load" },
    .{ .name = "MenuRestart", .english = "Restart" },
    .{ .name = "MenuSound", .english = "Sound" },
    .{ .name = "MenuSoundOn", .english = "Sound: on" },
    .{ .name = "MenuSoundOff", .english = "Sound: off" },
    .{ .name = "MenuMusic", .english = "Music" },
    .{ .name = "MenuEffects", .english = "Effects" },
    .{ .name = "MenuHelp", .english = "Help" },
    .{ .name = "MenuQuit", .english = "Quit" },
    .{ .name = "MenuBack", .english = "Back" },
    // The opening and ending cards (P76-07, D-390).
    .{ .name = "MenuStart", .english = "Start" },
    .{ .name = "MenuContinue", .english = "Continue" },
    .{ .name = "MenuUndo", .english = "Undo last move" },
    .{ .name = "MenuEnded", .english = "The End" },
    .{ .name = "MenuRestartAsk", .english = "Start again?" },
    .{ .name = "MenuSaveOver", .english = "Save over this game?" },
    .{ .name = "MenuSlotEmpty", .english = "Empty" },
    .{ .name = "MenuSlotDamaged", .english = "Damaged" },
    .{ .name = "MenuPlayed", .english = "{time} played", .slots = &.{"time"} },
    .{ .name = "MenuTurns", .english = "{turns} turns", .slots = &.{"turns"} },
    // The whole Help page in the game's own words; without it the page shows the lines below.
    .{ .name = "MenuHelpText", .english = "" },
    .{ .name = "HelpWalk", .english = "Click the floor to walk there." },
    .{ .name = "HelpClick", .english = "Click a thing or a person to use the chosen verb on it." },
    .{ .name = "HelpVerb", .english = "Right-click to change the verb." },
    .{ .name = "HelpType", .english = "Press Enter to type a command." },
    .{ .name = "HelpTyped", .english = "Type what you want to do, and press Enter." },
    .{ .name = "HelpChoose", .english = "Press a number, or click, to answer a question." },
    .{ .name = "HelpLog", .english = "Press L to bring back what was said." },
    .{ .name = "HelpMenu", .english = "Press P to open and close this menu." },
    // The phone panel (P76-05, D-387), whose Help is one line for a player with no mouse.
    .{ .name = "HelpTap", .english = "Pick a verb, then tap something in the picture." },
    .{ .name = "TouchContinue", .english = "Continue" },
    .{ .name = "TouchType", .english = "Type a command" },
    .{ .name = "TouchSend", .english = "Send" },
    .{ .name = "TouchHint", .english = "Hint" },
};

comptime {
    if (ENTRIES.len != @typeInfo(Key).@"enum".field_names.len) @compileError("phrase.ENTRIES needs one entry per Key");
}

pub const Error = error{ UnknownPhrase, UnknownPhraseSlot, UnclosedPhraseSlot, PhraseTooLong };

/// The key a script names, or null.
pub fn find(name: []const u8) ?Key {
    for (ENTRIES, 0..) |candidate, i| {
        if (std.mem.eql(u8, candidate.name, name)) return @enumFromInt(i);
    }
    return null;
}

pub fn entry(key: Key) Entry {
    return ENTRIES[@intFromEnum(key)];
}

/// The phrase's text: the game's override, else English.
pub fn text(world: *const World, key: Key) []const u8 {
    const e = entry(key);
    return world.phrase_override(e.name) orelse e.english;
}

/// Whether the phrase must keep some text: without these a player could not leave the menu or
/// begin the game.
pub fn needs_text(key: Key) bool {
    return key == .menu_resume or key == .menu_back or key == .menu_start;
}

/// Checks an override before it is stored: every `{slot}` must be one the phrase takes.
pub fn validate(key: Key, template: []const u8) Error!void {
    var rest = template;
    while (std.mem.indexOfScalar(u8, rest, '{')) |open| {
        const close = std.mem.indexOfScalarPos(u8, rest, open, '}') orelse return Error.UnclosedPhraseSlot;
        const slot = rest[open + 1 .. close];
        var known = false;
        for (entry(key).slots) |s| {
            if (std.mem.eql(u8, s, slot)) known = true;
        }
        if (!known) return Error.UnknownPhraseSlot;
        rest = rest[close + 1 ..];
    }
}

pub const Arg = struct { slot: []const u8, value: []const u8 };

/// Writes the phrase with each `{slot}` replaced by its argument. A slot without an argument
/// writes nothing; text that does not fit is `PhraseTooLong`.
pub fn render(world: *const World, key: Key, args: []const Arg, buf: []u8) Error![]const u8 {
    return fill(text(world, key), args, buf);
}

pub fn fill(template: []const u8, args: []const Arg, buf: []u8) Error![]const u8 {
    var w: std.Io.Writer = .fixed(buf);
    var rest = template;
    while (std.mem.indexOfScalar(u8, rest, '{')) |open| {
        w.writeAll(rest[0..open]) catch return Error.PhraseTooLong;
        const close = std.mem.indexOfScalarPos(u8, rest, open, '}') orelse return Error.UnclosedPhraseSlot;
        const slot = rest[open + 1 .. close];
        for (args) |arg| {
            if (std.mem.eql(u8, arg.slot, slot)) {
                w.writeAll(arg.value) catch return Error.PhraseTooLong;
                break;
            }
        }
        rest = rest[close + 1 ..];
    }
    w.writeAll(rest) catch return Error.PhraseTooLong;
    return w.buffered();
}

test "P48-09: phrases render in English, take overrides, and refuse unknown slots" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var buf: [96]u8 = undefined;
    try testing.expectEqualStrings("Look in the Archive.", try render(&world, .hint_room, &.{.{ .slot = "room", .value = "Archive" }}, &buf));
    try validate(.hint_room, "Cherchez dans {room}.");
    try world.set_phrase("HintRoom", "Cherchez dans {room}.");
    try testing.expectEqualStrings("Cherchez dans Archive.", try render(&world, .hint_room, &.{.{ .slot = "room", .value = "Archive" }}, &buf));
    try testing.expectError(Error.UnknownPhraseSlot, validate(.hint_room, "Look for {thing}."));
    try testing.expectError(Error.UnclosedPhraseSlot, validate(.hint_room, "Look in {room."));
    try testing.expectEqual(Key.narrate_use_on, find("NarrateUseOn").?);
    try testing.expect(find("Narrate") == null);
}
