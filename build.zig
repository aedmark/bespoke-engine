const std = @import("std");

/// Executable version. `tools/check_version.py` keeps this in lockstep with `build.zig.zon` and
/// both CLI outputs (P37-03).
const VERSION = "1.14.0";

// Although this function looks imperative, note that its job is to
// declaratively construct a build graph that will be executed by an external
// runner.
/// Stack for the wasm modules; see the note at `wasm_exe.stack_size`.
const WASM_STACK_BYTES: u64 = 8 * 1024 * 1024;

pub fn build(b: *std.Build) void {
    // Standard target options allows the person running `zig build` to choose
    // what target to build for. Here we do not override the defaults, which
    // means any target is allowed, and the default is native. Other options
    // for restricting supported target set are available.
    const target = b.standardTargetOptions(.{});

    // Standard optimization options allow the person running `zig build` to select
    // between Debug, ReleaseSafe, ReleaseFast, and ReleaseSmall. Here we do not
    // set a preferred release mode, allowing the user to decide how to optimize.
    const optimize = b.standardOptimizeOption(.{});

    // Zig 0.17 removed `@cImport`; the SDL2 headers become the `sdl` module here, and every
    // native module whose code reaches the display imports it (P37-01). Wasm modules get none:
    // the renderer names `sdl` only on a native target.
    const sdl_c = b.addTranslateC(.{
        .root_source_file = b.path("src/display/sdl.h"),
        .target = target,
        .optimize = optimize,
    });
    const sdl_mod = sdl_c.createModule();

    // Named apart from the `bespoke` CLI so a game's build can fetch the CLI by artifact name
    // to compile its script (P29-03, D-066); Zig refuses a name two installed artifacts share.
    const lib = b.addLibrary(.{
        // Zig 0.15 builds native Debug code with its own backend, whose linker cannot handle
        // the relocations in the SDL2 and C objects we link; LLVM can (P37-01).
        .use_llvm = true,
        .linkage = .static,
        .name = "bespoke-core",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "sdl", .module = sdl_mod }},
        }),
    });

    // This declares intent for the library to be installed into the standard
    // location when the user invokes the "install" step (the default step when
    // running `zig build`).
    b.installArtifact(lib);

    const exe = b.addExecutable(.{
        // Zig 0.15 builds native Debug code with its own backend, whose linker cannot handle
        // the relocations in the SDL2 and C objects we link; LLVM can (P37-01).
        .use_llvm = true,
        .name = "bespoke",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "sdl", .module = sdl_mod }},
        }),
    });
    exe.root_module.link_libc = true;
    exe.root_module.linkSystemLibrary("SDL2", .{});
    // `bespoke init` records this checkout as a new project's engine (P29-01, D-063).
    const build_opts = b.addOptions();
    build_opts.addOption([]const u8, "engine_root", b.root.joinString(b.allocator, ".") catch @panic("OOM"));
    build_opts.addOption([]const u8, "version", VERSION);
    build_opts.addOption(bool, "desktop", true);
    // P74-04, D-355: compile every script in far mode, so `zig build test-proofs -Dforce-far`
    // shows the far forms change nothing the goldens record.
    const force_far = b.option(bool, "force-far", "Compile every script with far jumps and targets, for the far-mode golden check (P74-04, D-355)") orelse false;
    build_opts.addOption(bool, "force_far", force_far);
    exe.root_module.addOptions("build_options", build_opts);
    const engine_license = b.path("LICENSE");
    exe.root_module.addAnonymousImport("engine_license", .{ .root_source_file = engine_license });

    // This declares intent for the executable to be installed into the
    // standard location when the user invokes the "install" step (the default
    // step when running `zig build`).
    b.installArtifact(exe);

    // This *creates* a Run step in the build graph, to be executed when another
    // step is evaluated that depends on it. The next line below will establish
    // such a dependency.
    const run_cmd = b.addRunArtifact(exe);

    // By making the run step depend on the install step, it will be run from the
    // installation directory rather than directly from within the cache directory.
    // This is not necessary, however, if the application depends on other installed
    // files, this ensures they will be present and in the expected location.
    run_cmd.step.dependOn(b.getInstallStep());

    // This allows the user to pass arguments to the application in the build
    // command itself, like this: `zig build run -- arg1 arg2 etc`
    run_cmd.addPassthruArgs();

    // This creates a build step. It will be visible in the `zig build --help` menu,
    // and can be selected like this: `zig build run`
    // This will evaluate the `run` step rather than the default, which is "install".
    const run_step = b.step("run", "Run the engine CLI (bespoke run/compile/check)");
    run_step.dependOn(&run_cmd.step);

    // Release downloads must not encode the builder's checkout as their engine dependency.
    // Keep the normal CLI artifact and its Zig build consumers unchanged.
    if (target.result.os.tag == .linux and target.result.cpu.arch == .x86_64 and target.result.abi == .gnu) {
        const release_step = b.step("release-linux", "Build the Linux x86_64 static CLI and SDL2 desktop downloads");
        var desktop_query = target.query;
        desktop_query.cpu_model = .baseline;
        const desktop_target = b.resolveTargetQuery(desktop_query);
        const release_sdl = b.addTranslateC(.{
            .root_source_file = b.path("src/display/sdl.h"),
            .target = desktop_target,
            .optimize = .ReleaseSafe,
        }).createModule();
        for ([_]bool{ false, true }) |desktop| {
            const release_target = if (desktop) desktop_target else b.resolveTargetQuery(.{
                .cpu_arch = .x86_64,
                .cpu_model = .baseline,
                .os_tag = .linux,
                .abi = .musl,
            });
            const release_opts = b.addOptions();
            release_opts.addOption([]const u8, "engine_root", "");
            release_opts.addOption([]const u8, "version", VERSION);
            release_opts.addOption(bool, "desktop", desktop);
            release_opts.addOption(bool, "force_far", false);
            const release_exe = b.addExecutable(.{
                .name = "bespoke",
                .use_llvm = true,
                .linkage = if (desktop) .dynamic else .static,
                .root_module = b.createModule(.{
                    .root_source_file = b.path("src/main.zig"),
                    .target = release_target,
                    .optimize = .ReleaseSafe,
                    .strip = true,
                    .link_libc = desktop,
                }),
            });
            release_exe.root_module.addOptions("build_options", release_opts);
            release_exe.root_module.addAnonymousImport("engine_license", .{ .root_source_file = engine_license });
            if (desktop) {
                release_exe.root_module.addImport("sdl", release_sdl);
                release_exe.root_module.linkSystemLibrary("SDL2", .{});
            }
            const dir: std.Build.InstallDir = .{ .custom = if (desktop) "release/linux-desktop" else "release/linux-static" };
            release_step.dependOn(&b.addInstallArtifact(release_exe, .{ .dest_dir = .{ .override = dir } }).step);
        }
    }

    // --- Proofs of concept (D-031) ---
    // The engine is exported as the `bespoke` module. Proofs import it by name and live outside
    // src/, so the compiler rejects any attempt by engine code to import a proof: the boundary is
    // enforced by module paths, not by convention.
    // A game built for the browser asks for this module with a wasm target; that build uses no
    // libc and none of the SDL display code, so neither is linked there (P29-03, D-066).
    const is_wasm = target.result.cpu.arch.isWasm();
    const bespoke_mod = b.addModule("bespoke", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = !is_wasm,
    });
    if (!is_wasm) {
        bespoke_mod.linkSystemLibrary("SDL2", .{});
        bespoke_mod.addImport("sdl", sdl_mod);
    }

    // P46-05 (D-156): The Lamplighter's Round keeps its art as PNG files beside its script. The
    // CLI compiles them into a package here, which is the one form the desktop proof, its
    // headless golden, and its browser deck load: the runtime never decodes PNG (D-151).
    const lamplighter_pack = b.addRunArtifact(exe);
    lamplighter_pack.addArg("compile");
    lamplighter_pack.addFileArg(b.path("proofs/scripts/lamplighter/lamplighter.bespoke"));
    lamplighter_pack.addArg("-o");
    const lamplighter_bspk = lamplighter_pack.addOutputFileArg("lamplighter.bspk");
    // Full paths, so tests/test_draw_art.py can see that every painted image is an input.
    for ([_][]const u8{
        "proofs/scripts/lamplighter/tallow_lane.png",
        "proofs/scripts/lamplighter/tallow_lane_layers.png",
        "proofs/scripts/lamplighter/market_steps.png",
        "proofs/scripts/lamplighter/market_steps_layers.png",
        "proofs/scripts/lamplighter/nell.png",
        "proofs/scripts/lamplighter/hobb.png",
        "proofs/scripts/lamplighter/pike.png",
        "proofs/scripts/lamplighter/cask.png",
        "proofs/scripts/lamplighter/lamp.png",
    }) |art_path| {
        lamplighter_pack.addFileInput(b.path(art_path));
    }
    // The script includes its art and talk (P48-15, D-169); a change to either rebuilds it.
    for ([_][]const u8{ "art", "talk" }) |part| {
        lamplighter_pack.addFileInput(b.path(b.fmt("proofs/scripts/lamplighter/{s}.bespoke", .{part})));
    }

    // P49-01 (D-190): The Tide Beacon compiles its PNG backdrop and inline Keeper sprite into
    // a package with 4 palette colour cycles.
    const tide_beacon_pack = b.addRunArtifact(exe);
    tide_beacon_pack.addArg("compile");
    tide_beacon_pack.addFileArg(b.path("proofs/scripts/tide_beacon/tide_beacon.bespoke"));
    tide_beacon_pack.addArg("-o");
    const tide_beacon_bspk = tide_beacon_pack.addOutputFileArg("tide_beacon.bspk");
    tide_beacon_pack.addFileInput(b.path("proofs/scripts/tide_beacon/tide_beacon_bg.png"));

    // D-232: a demo whose script draws its own art (PNGs painted by tools/draw_art.py) compiles
    // into a package here, as the two above do, and its proof, browser deck, and render goldens
    // load that package, so every window draws the same picture. One line per demo.
    const ScriptPackage = struct { name: []const u8, script: []const u8, inputs: []const []const u8 };
    const script_packages = [_]ScriptPackage{
        .{ .name = "spitting_contest", .script = "proofs/scripts/spitting_contest.bespoke", .inputs = &.{
            "proofs/scripts/art/spitting_contest/pip-spitting-green.png",
            "proofs/scripts/art/spitting_contest/windsock.png",
            "proofs/scripts/art/spitting_contest/pegs.png",
        } },
        .{ .name = "word_foundry", .script = "proofs/scripts/word_foundry.bespoke", .inputs = &.{
            "proofs/scripts/art/word_foundry/word-foundry.png",
            "proofs/scripts/art/word_foundry/chalk-power.png",
            "proofs/scripts/art/word_foundry/chalk-element.png",
            "proofs/scripts/art/word_foundry/chalk-form.png",
            "proofs/scripts/art/word_foundry/crucible.png",
        } },
        .{ .name = "saltmarket", .script = "proofs/scripts/saltmarket.bespoke", .inputs = &.{
            "proofs/scripts/art/saltmarket/saltmarket.png",
            "proofs/scripts/art/saltmarket/logbook.png",
        } },
        .{ .name = "cinder_table", .script = "proofs/scripts/cinder_table.bespoke", .inputs = &.{
            "proofs/scripts/art/cinder_table/the-cinder-table.png",
            "proofs/scripts/art/cinder_table/tally-board.png",
        } },
        .{ .name = "tavern_heist", .script = "scenarios/scripts/tavern_heist.bespoke", .inputs = &.{
            "scenarios/scripts/art/tavern_heist/tavern.png",
        } },
        .{ .name = "village", .script = "proofs/scripts/village.bespoke", .inputs = &.{
            "proofs/scripts/art/village/living-village.png",
        } },
        .{ .name = "grog_puzzle", .script = "proofs/scripts/grog_puzzle.bespoke", .inputs = &.{
            "proofs/scripts/art/grog_puzzle/saltglass-stockade.png",
            "proofs/scripts/art/grog_puzzle/cell-lock.png",
        } },
        .{ .name = "grid_puzzle", .script = "proofs/scripts/grid_puzzle.bespoke", .inputs = &.{
            "proofs/scripts/art/grid_puzzle/hollin-keep-gallery.png",
            "proofs/scripts/art/grid_puzzle/panel-west.png",
            "proofs/scripts/art/grid_puzzle/panel-mid.png",
            "proofs/scripts/art/grid_puzzle/panel-east.png",
            "proofs/scripts/art/grid_puzzle/door-panel.png",
        } },
        .{ .name = "observatory_puzzle", .script = "proofs/scripts/observatory_puzzle.bespoke", .inputs = &.{
            "proofs/scripts/art/observatory_puzzle/larkspur-observatory.png",
        } },
        .{ .name = "lamp_point", .script = "proofs/scripts/lamp_point.bespoke", .inputs = &.{
            "proofs/scripts/art/lamp_point/lamp-point.png",
            "proofs/scripts/art/lamp_point/wreckers-cellar.png",
            "proofs/scripts/art/lamp_point/old-anchor.png",
        } },
        .{ .name = "bell_tower", .script = "proofs/scripts/bell_tower.bespoke", .inputs = &.{
            "proofs/scripts/art/bell_tower/bell-tower-base.png",
            "proofs/scripts/art/bell_tower/bell-tower-belfry.png",
            "proofs/scripts/art/bell_tower/brazier.png",
            "proofs/scripts/art/bell_tower/stairwell.png",
            "proofs/scripts/art/bell_tower/great-bell.png",
            "proofs/scripts/art/bell_tower/iron-chain.png",
            "proofs/scripts/art/bell_tower/tuning-fork.png",
            "proofs/scripts/art/bell_tower/beacon.png",
        } },
        .{ .name = "valerius", .script = "proofs/scripts/valerius.bespoke", .inputs = &.{
            "proofs/scripts/art/valerius/greyhold-store.png",
            "proofs/scripts/art/valerius/greyhold-gate.png",
        } },
        .{ .name = "long_gallery", .script = "proofs/scripts/long_gallery.bespoke", .inputs = &.{
            "proofs/scripts/art/long_gallery/long-gallery.png",
            "proofs/scripts/art/long_gallery/locked-studio.png",
        } },
        .{ .name = "borrowed_beard", .script = "proofs/scripts/borrowed_beard.bespoke", .inputs = &.{
            "proofs/scripts/art/borrowed_beard/inn-landing.png",
            "proofs/scripts/art/borrowed_beard/net-loft-yard.png",
            "proofs/scripts/art/borrowed_beard/gate-gap.png",
            "proofs/scripts/art/borrowed_beard/harbour-office.png",
            "proofs/scripts/art/borrowed_beard/berth-counter.png",
            "proofs/scripts/art/borrowed_beard/inn-landing-layers.png",
            "proofs/scripts/art/borrowed_beard/net-loft-yard-layers.png",
            "proofs/scripts/art/borrowed_beard/harbour-office-layers.png",
            "proofs/scripts/art/borrowed_beard/tamsin.png",
            "proofs/scripts/art/borrowed_beard/tamsin-beard.png",
            "proofs/scripts/art/borrowed_beard/rook.png",
            "proofs/scripts/art/borrowed_beard/wick.png",
            "proofs/scripts/art/borrowed_beard/bramble.png",
        } },
        .{ .name = "three_tides", .script = "proofs/scripts/three_tides.bespoke", .inputs = &.{
            "proofs/scripts/art/three_tides/charter-yard.png",
            "proofs/scripts/art/three_tides/brine-s-boarding-house.png",
            "proofs/scripts/art/three_tides/gull-roost.png",
            "proofs/scripts/art/three_tides/tide-well.png",
            "proofs/scripts/art/three_tides/orange-tree.png",
            "proofs/scripts/art/three_tides/giant-orange-tree.png",
            "proofs/scripts/art/three_tides/gull-banner.png",
        } },
        .{ .name = "sword_fighting", .script = "proofs/scripts/sword_fighting.bespoke", .inputs = &.{
            "proofs/scripts/art/sword_fighting/tidewalk.png",
            "proofs/scripts/art/sword_fighting/fencing-yard.png",
            "proofs/scripts/art/sword_fighting/drowned-lantern.png",
        } },
        .{ .name = "weathercock", .script = "proofs/scripts/weathercock.bespoke", .inputs = &.{
            "proofs/scripts/art/weathercock/wren-s-attic.png",
            "proofs/scripts/art/weathercock/the-customs-house.png",
            "proofs/scripts/art/weathercock/beacon-hill.png",
            "proofs/scripts/art/weathercock/weathercock.png",
            "proofs/scripts/art/weathercock/crank.png",
            "proofs/scripts/art/weathercock/sluice.png",
            "proofs/scripts/art/weathercock/fog-whirl.png",
            "proofs/scripts/art/weathercock/note.png",
        } },
    };
    var script_bspk: [script_packages.len]std.Build.LazyPath = undefined;
    for (script_packages, 0..) |sp, i| {
        const pack = b.addRunArtifact(exe);
        pack.addArg("compile");
        pack.addFileArg(b.path(sp.script));
        pack.addArg("-o");
        script_bspk[i] = pack.addOutputFileArg(b.fmt("{s}.bspk", .{sp.name}));
        for (sp.inputs) |input| pack.addFileInput(b.path(input));
    }

    const proofs_exe = b.addExecutable(.{
        // Zig 0.15 builds native Debug code with its own backend, whose linker cannot handle
        // the relocations in the SDL2 and C objects we link; LLVM can (P37-01).
        .use_llvm = true,
        .name = "bespoke-proofs",
        .root_module = b.createModule(.{
            .root_source_file = b.path("proofs/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    proofs_exe.root_module.addImport("bespoke", bespoke_mod);
    proofs_exe.root_module.addAnonymousImport("lamplighter_bspk", .{ .root_source_file = lamplighter_bspk });
    proofs_exe.root_module.addAnonymousImport("tide_beacon_bspk", .{ .root_source_file = tide_beacon_bspk });
    for (script_packages, script_bspk) |sp, lp| proofs_exe.root_module.addAnonymousImport(b.fmt("{s}_bspk", .{sp.name}), .{ .root_source_file = lp });
    proofs_exe.root_module.addOptions("build_options", build_opts);
    proofs_exe.root_module.link_libc = true;
    proofs_exe.root_module.linkSystemLibrary("SDL2", .{});

    const install_proofs = b.addInstallArtifact(proofs_exe, .{});
    const proofs_step = b.step("proofs", "Build the proofs-of-concept binary (bespoke-proofs)");
    proofs_step.dependOn(&install_proofs.step);

    const run_proof_cmd = b.addRunArtifact(proofs_exe);
    run_proof_cmd.step.dependOn(&install_proofs.step);
    run_proof_cmd.addPassthruArgs();
    const run_proof_step = b.step("run-proof", "Run a proof of concept, e.g. `zig build run-proof -- --bell-tower --headless`");
    run_proof_step.dependOn(&run_proof_cmd.step);

    // Creates a step for unit testing. This only builds the test executable
    // but does not run it.
    const lib_unit_tests = b.addTest(.{
        // Zig 0.15 builds native Debug code with its own backend, whose linker cannot handle
        // the relocations in the SDL2 and C objects we link; LLVM can (P37-01).
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "sdl", .module = sdl_mod }},
        }),
    });
    lib_unit_tests.root_module.link_libc = true;
    lib_unit_tests.root_module.linkSystemLibrary("SDL2", .{});

    const run_lib_unit_tests = b.addRunArtifact(lib_unit_tests);

    const exe_unit_tests = b.addTest(.{
        // Zig 0.15 builds native Debug code with its own backend, whose linker cannot handle
        // the relocations in the SDL2 and C objects we link; LLVM can (P37-01).
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "sdl", .module = sdl_mod }},
        }),
    });
    exe_unit_tests.root_module.addOptions("build_options", build_opts);
    exe_unit_tests.root_module.addAnonymousImport("engine_license", .{ .root_source_file = engine_license });
    exe_unit_tests.root_module.link_libc = true;
    exe_unit_tests.root_module.linkSystemLibrary("SDL2", .{});

    const run_exe_unit_tests = b.addRunArtifact(exe_unit_tests);
    // The authoring guide's examples are read at test time (P29-02, D-064); declaring the file
    // makes an edit to the guide re-run the tests instead of reusing a cached pass.
    run_exe_unit_tests.addFileInput(b.path("docs/AUTHORING.md"));

    // P38-03 (D-107): compile a host outside src/ against only the documented supported API.
    // This catches a renamed or moved contract symbol independently of engine-internal tests.
    const supported_api_tests = b.addTest(.{
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/supported_host.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    supported_api_tests.root_module.addImport("bespoke", bespoke_mod);
    supported_api_tests.root_module.link_libc = true;
    supported_api_tests.root_module.linkSystemLibrary("SDL2", .{});
    const run_supported_api_tests = b.addRunArtifact(supported_api_tests);

    // P47-01 (D-192): the Studio's project table and check, built natively against the same
    // supported `bespoke` module the Studio's wasm build uses, so `zig build test` covers it.
    const studio_tests = b.addTest(.{
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("studio/project.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    studio_tests.root_module.addImport("bespoke", bespoke_mod);
    studio_tests.root_module.link_libc = true;
    studio_tests.root_module.linkSystemLibrary("SDL2", .{});
    const run_studio_tests = b.addRunArtifact(studio_tests);

    // P61-03 (D-294): Harbour in depth, through the same `Game` its text page and native route
    // run, so `zig build test` covers the quay's floors and movers.
    const harbour_tests = b.addTest(.{
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("scenarios/harbour/game_test.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    harbour_tests.root_module.addImport("bespoke", bespoke_mod);
    // `-Dforce-far` (P74-04, D-355) reaches Harbour's `Game` in all three of its builds.
    const harbour_opts = b.addOptions();
    harbour_opts.addOption(bool, "force_far", force_far);
    harbour_tests.root_module.addOptions("harbour_options", harbour_opts);
    harbour_tests.root_module.link_libc = true;
    harbour_tests.root_module.linkSystemLibrary("SDL2", .{});
    const run_harbour_tests = b.addRunArtifact(harbour_tests);

    const fuzz_tests = b.addTest(.{
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/fuzz.zig"),
            .target = target,
            .optimize = .Debug,
            .imports = &.{.{ .name = "bespoke", .module = bespoke_mod }},
        }),
    });
    const test_fuzz_step = b.step("test-fuzz", "Run bounded input mutation tests");
    test_fuzz_step.dependOn(&b.addRunArtifact(fuzz_tests).step);

    // The language conformance suite (P48-18, D-173): scripts with expected facts, output, and
    // diagnostic kinds, run through the stock CLI so it pins behaviour, not engine internals.
    const conformance = b.addSystemCommand(&.{ "python3", "tools/check_conformance.py", "--bespoke" });
    conformance.addArtifactArg(exe);
    conformance.has_side_effects = true;
    const test_conformance_step = b.step("test-conformance", "Run the language conformance suite");
    test_conformance_step.dependOn(&conformance.step);

    const proofs_unit_tests = b.addTest(.{
        // Zig 0.15 builds native Debug code with its own backend, whose linker cannot handle
        // the relocations in the SDL2 and C objects we link; LLVM can (P37-01).
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("proofs/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    proofs_unit_tests.root_module.addAnonymousImport("tavern_script", .{ .root_source_file = b.path("scenarios/scripts/tavern_heist.bespoke") });
    proofs_unit_tests.root_module.addImport("bespoke", bespoke_mod);
    proofs_unit_tests.root_module.addAnonymousImport("lamplighter_bspk", .{ .root_source_file = lamplighter_bspk });
    proofs_unit_tests.root_module.addAnonymousImport("tide_beacon_bspk", .{ .root_source_file = tide_beacon_bspk });
    for (script_packages, script_bspk) |sp, lp| proofs_unit_tests.root_module.addAnonymousImport(b.fmt("{s}_bspk", .{sp.name}), .{ .root_source_file = lp });
    proofs_unit_tests.root_module.addOptions("build_options", build_opts);

    // Characterization goldens (P32-07): proofs/golden_test.zig compares each proof's headless
    // transcript with proofs/golden/<proof>.txt. `-Dupdate-goldens` rewrites them deliberately.
    const golden_opts = b.addOptions();
    const update_goldens = b.option(bool, "update-goldens", "Rewrite proofs/golden/*.txt and scenarios/signal_47/golden.txt from current output (P32-07, D-336)") orelse false;
    golden_opts.addOption(bool, "update_goldens", update_goldens);
    golden_opts.addOption([]const u8, "golden_dir", b.root.joinString(b.allocator, "proofs/golden") catch @panic("OOM"));
    // P50-02: `-Dsnapshot-backdrops=<dir>` also writes each code-drawn scene's backdrop there as
    // raw 320x180 RGBA, for `tools/build_examples.py` to turn into PNGs. Empty: no snapshots.
    golden_opts.addOption([]const u8, "snapshot_art_dir", b.root.joinString(b.allocator, "proofs/scripts/art") catch @panic("OOM"));
    golden_opts.addOption([]const u8, "snapshot_dir", b.option([]const u8, "snapshot-backdrops", "Write each proof scene's code-drawn backdrop as 320x180 RGBA into this folder (P50-02)") orelse "");
    proofs_unit_tests.root_module.addOptions("golden_options", golden_opts);

    // D-336: Signal 47's walkthrough golden and the branches that once ran twice, so
    // `zig build test` plays the showcase game rather than only packing it.
    const signal_47_opts = b.addOptions();
    signal_47_opts.addOption(bool, "update_goldens", update_goldens);
    signal_47_opts.addOption(bool, "force_far", force_far);
    const signal_47_tests = b.addTest(.{
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("scenarios/signal_47/game_test.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    signal_47_tests.root_module.addImport("bespoke", bespoke_mod);
    signal_47_tests.root_module.addOptions("signal_47_options", signal_47_opts);
    signal_47_tests.root_module.link_libc = true;
    signal_47_tests.root_module.linkSystemLibrary("SDL2", .{});
    const run_signal_47_tests = b.addRunArtifact(signal_47_tests);
    // The script, art, walkthrough, and golden are read at run time, not build inputs.
    run_signal_47_tests.has_side_effects = true;
    proofs_unit_tests.root_module.link_libc = true;
    proofs_unit_tests.root_module.linkSystemLibrary("SDL2", .{});
    const run_proofs_unit_tests = b.addRunArtifact(proofs_unit_tests);
    // The render test compares each Studio example backdrop with its proof's theme (P50-02); the
    // PNGs are read at run time, so each is an input of this run (tests/test_examples.py keeps
    // the list in step with the folder).
    for (STUDIO_SNAPSHOTS) |path| run_proofs_unit_tests.addFileInput(b.path(path));

    // P37-03: exercise the installed interfaces instead of comparing constants in-process.
    // The checker reads the package manifest, runs each compiled CLI, and requires exact output.
    const check_version = b.addSystemCommand(&.{"python3"});
    check_version.addFileArg2(b.path("tools/check_version.py"), .{});
    check_version.addFileArg2(b.path("build.zig.zon"), .{});
    check_version.addArtifactArg2(exe, .{});
    check_version.addArtifactArg2(proofs_exe, .{});
    const version_check_step = b.step("version-check", "Check the manifest and CLI versions agree");
    version_check_step.dependOn(&check_version.step);

    // Similar to creating the run step earlier, this exposes a `test` step to
    // the `zig build --help` menu, providing a way for the user to request
    // running the unit tests.
    const test_step = b.step("test", "Run engine, proof, and Studio tests");
    test_step.dependOn(&run_lib_unit_tests.step);
    test_step.dependOn(&run_exe_unit_tests.step);
    test_step.dependOn(&run_supported_api_tests.step);
    test_step.dependOn(&run_proofs_unit_tests.step);
    test_step.dependOn(&run_studio_tests.step);
    test_step.dependOn(&run_harbour_tests.step);
    test_step.dependOn(&run_signal_47_tests.step);
    test_step.dependOn(&check_version.step);

    b.step("test-studio", "Run the Studio's project tests only (studio/)").dependOn(&run_studio_tests.step);

    const test_engine_step = b.step("test-engine", "Run engine tests only (src/)");
    test_engine_step.dependOn(&run_lib_unit_tests.step);
    test_engine_step.dependOn(&run_exe_unit_tests.step);
    test_engine_step.dependOn(&run_supported_api_tests.step);

    const test_proofs_step = b.step("test-proofs", "Run proof-of-concept tests only (proofs/)");
    test_proofs_step.dependOn(&run_proofs_unit_tests.step);

    b.step("test-harbour", "Run Harbour's in-depth test only (scenarios/harbour/)").dependOn(&run_harbour_tests.step);
    b.step("test-signal-47", "Run Signal 47's walkthrough golden and branch tests only (scenarios/signal_47/)").dependOn(&run_signal_47_tests.step);

    // P29-03 (D-066): the reference template is what `bespoke init` writes. This step generates
    // a project into the cache, then runs its tests, its bundled release build, and its browser
    // build with this checkout as the engine. It runs nested `zig build`s, so it stays out of
    // `zig build test`.
    // Zig 0.17 keeps the configure phase free of file system work, so the folder is cleared and
    // made by a run step; the template check runs on Linux, where `sh`, `rm`, and `mkdir` do.
    const template_root = b.root.joinString(b.allocator, ".zig-cache/tmp") catch @panic("OOM");
    const engine_here = b.root.joinString(b.allocator, ".") catch @panic("OOM");
    const starter_dir = b.pathJoin(&.{ template_root, "template_check" });
    const text_dir = b.pathJoin(&.{ template_root, "template_text_check" });
    const clear_template = b.addSystemCommand(&.{ "sh", "-c", b.fmt("rm -rf '{s}' '{s}' && mkdir -p '{s}'", .{ starter_dir, text_dir, template_root }) });
    clear_template.has_side_effects = true;
    const init_template = b.addRunArtifact(exe);
    init_template.has_side_effects = true;
    init_template.addArgs(&.{ "init", "template_check", "--engine", engine_here });
    init_template.setCwd(.{ .cwd_relative = template_root });
    init_template.step.dependOn(&clear_template.step);
    const check_template_notice = b.addSystemCommand(&.{"cmp"});
    check_template_notice.addFileArg2(engine_license, .{});
    check_template_notice.addFileArg2(.{ .cwd_relative = b.pathJoin(&.{ starter_dir, "LICENSE-BeSpoke" }) }, .{});
    check_template_notice.step.dependOn(&init_template.step);
    var previous: *std.Build.Step = &check_template_notice.step;
    const template_steps = [_][]const []const u8{
        &.{ "build", "test" },
        &.{ "build", "-Dbundle", "-Doptimize=ReleaseSafe" },
        &.{ "build", "web" },
    };
    for (template_steps) |args| {
        const nested = b.addSystemCommand(&.{b.graph.zig_exe});
        nested.addArgs(args);
        nested.setCwd(.{ .cwd_relative = starter_dir });
        nested.has_side_effects = true;
        nested.step.dependOn(previous);
        previous = &nested.step;
    }
    // P49-06 (D-194): editing only an included script rebuilds the starter's package.
    const template_deps = b.addSystemCommand(&.{"sh"});
    template_deps.addFileArg(b.path("tools/check_template_deps.sh"));
    template_deps.addArgs(&.{ starter_dir, b.graph.zig_exe });
    template_deps.has_side_effects = true;
    template_deps.step.dependOn(previous);
    previous = &template_deps.step;

    const init_text_template = b.addRunArtifact(exe);
    init_text_template.has_side_effects = true;
    init_text_template.addArgs(&.{ "init", "template_text_check", "--template", "text", "--engine", engine_here });
    init_text_template.setCwd(.{ .cwd_relative = template_root });
    init_text_template.step.dependOn(previous);
    const check_text_notice = b.addSystemCommand(&.{"cmp"});
    check_text_notice.addFileArg2(engine_license, .{});
    check_text_notice.addFileArg2(.{ .cwd_relative = b.pathJoin(&.{ text_dir, "LICENSE-BeSpoke" }) }, .{});
    check_text_notice.step.dependOn(&init_text_template.step);
    previous = &check_text_notice.step;
    for (template_steps) |args| {
        const nested = b.addSystemCommand(&.{b.graph.zig_exe});
        nested.addArgs(args);
        nested.setCwd(.{ .cwd_relative = text_dir });
        nested.has_side_effects = true;
        nested.step.dependOn(previous);
        previous = &nested.step;
    }
    const text_smoke = b.addSystemCommand(&.{ "node", "web/smoke.js" });
    text_smoke.setCwd(.{ .cwd_relative = text_dir });
    text_smoke.has_side_effects = true;
    text_smoke.step.dependOn(previous);
    previous = &text_smoke.step;

    const test_template_step = b.step("test-template", "Generate stage and text projects with `bespoke init` and run their tests, bundle, and web builds");
    test_template_step.dependOn(previous);

    // Phase 19 (P19-01): Zero-dependency WebAssembly (wasm32-freestanding) target
    const wasm_target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .freestanding,
    });
    const wasm_exe = b.addExecutable(.{
        // Zig 0.15 builds native Debug code with its own backend, whose linker cannot handle
        // the relocations in the SDL2 and C objects we link; LLVM can (P37-01).
        .use_llvm = true,
        .name = "bespoke",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/wasm_engine.zig"),
            .target = wasm_target,
            .optimize = .ReleaseSmall,
        }),
    });
    wasm_exe.entry = .disabled;
    wasm_exe.rdynamic = true;
    // The runtime is about 1.2 MB and `WasmRuntime.init` returns it by value, so the default
    // 1 MB wasm stack overflows on the first `wasm_init` (found in P32-04, D-042).
    wasm_exe.stack_size = WASM_STACK_BYTES;

    const install_wasm = b.addInstallArtifact(wasm_exe, .{});
    const wasm_step = b.step("wasm", "Build the engine's WebAssembly module with its neutral demo deck");
    wasm_step.dependOn(&install_wasm.step);

    // P32-04 (D-042): the proofs' decks in their own module, against the engine built for wasm.
    // No SDL here: the wasm build references none of the display code.
    const wasm_bespoke = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = wasm_target,
        .optimize = .ReleaseSmall,
    });
    const wasm_proofs_exe = b.addExecutable(.{
        // Zig 0.15 builds native Debug code with its own backend, whose linker cannot handle
        // the relocations in the SDL2 and C objects we link; LLVM can (P37-01).
        .use_llvm = true,
        .name = "bespoke-proofs",
        .root_module = b.createModule(.{
            .root_source_file = b.path("proofs/wasm_main.zig"),
            .target = wasm_target,
            .optimize = .ReleaseSmall,
        }),
    });
    wasm_proofs_exe.root_module.addImport("bespoke", wasm_bespoke);
    // The Tavern Heist deck runs the stock scenario script (P30-05, D-069).
    wasm_proofs_exe.root_module.addAnonymousImport("tavern_script", .{ .root_source_file = b.path("scenarios/scripts/tavern_heist.bespoke") });
    wasm_proofs_exe.root_module.addAnonymousImport("lamplighter_bspk", .{ .root_source_file = lamplighter_bspk });
    wasm_proofs_exe.root_module.addAnonymousImport("tide_beacon_bspk", .{ .root_source_file = tide_beacon_bspk });
    for (script_packages, script_bspk) |sp, lp| wasm_proofs_exe.root_module.addAnonymousImport(b.fmt("{s}_bspk", .{sp.name}), .{ .root_source_file = lp });
    wasm_proofs_exe.entry = .disabled;
    wasm_proofs_exe.rdynamic = true;
    wasm_proofs_exe.stack_size = WASM_STACK_BYTES;
    const install_wasm_proofs = b.addInstallArtifact(wasm_proofs_exe, .{});
    const wasm_proofs_step = b.step("wasm-proofs", "Build the proofs' WebAssembly module (bespoke-proofs.wasm)");
    wasm_proofs_step.dependOn(&install_wasm_proofs.step);

    // P41-01: the same headless workload and optimization mode on both hosts.
    const bench_step = b.step("bench", "Measure headless simulation on this host and in Chrome");
    const bench_native = b.addExecutable(.{
        .name = "bespoke-bench-native",
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/native.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseFast,
        }),
    });
    const fast_native_core = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
    });
    bench_native.root_module.addImport("bespoke", fast_native_core);
    const bench_wasm = b.addExecutable(.{
        .name = "bespoke-bench-browser",
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/browser.zig"),
            .target = wasm_target,
            .optimize = .ReleaseFast,
            // `bench/run.js` compiles the module on the page's main thread, which Chrome
            // refuses past 8 MB. With debug info it reached 8.6 MB in 1.14.0; stripped it is
            // about 2 MB, and the timings are the same code.
            .strip = true,
        }),
    });
    const fast_wasm_core = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = wasm_target,
        .optimize = .ReleaseFast,
    });
    bench_wasm.root_module.addImport("bespoke", fast_wasm_core);
    bench_wasm.entry = .disabled;
    bench_wasm.rdynamic = true;
    const run_bench = b.addSystemCommand(&.{"node"});
    run_bench.addFileArg(b.path("bench/run.js"));
    run_bench.addArtifactArg(bench_native);
    run_bench.addArtifactArg(bench_wasm);
    run_bench.has_side_effects = true;
    bench_step.dependOn(&run_bench.step);

    // P41-02: the supported-API reference game runs from one host on Linux and Wasm.
    const harbour_native = b.addExecutable(.{
        .name = "bespoke-harbour",
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("scenarios/harbour/native.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseFast,
        }),
    });
    harbour_native.root_module.addImport("bespoke", fast_native_core);
    harbour_native.root_module.addOptions("harbour_options", harbour_opts);
    const harbour_headless = b.addRunArtifact(harbour_native);
    harbour_headless.addPassthruArgs();
    harbour_headless.has_side_effects = true;
    b.step("harbour-native", "Run the reference game's headless route with a new .sav output path").dependOn(&harbour_headless.step);

    const harbour_wasm = b.addExecutable(.{
        .name = "bespoke-harbour-web",
        .use_llvm = true,
        .root_module = b.createModule(.{
            .root_source_file = b.path("scenarios/harbour/browser.zig"),
            .target = wasm_target,
            .optimize = .ReleaseFast,
            .strip = true,
        }),
    });
    harbour_wasm.root_module.addImport("bespoke", fast_wasm_core);
    harbour_wasm.root_module.addOptions("harbour_options", harbour_opts);
    harbour_wasm.entry = .disabled;
    harbour_wasm.rdynamic = true;
    const run_harbour = b.addSystemCommand(&.{"node"});
    run_harbour.addFileArg(b.path("scenarios/harbour/verify.js"));
    run_harbour.addArtifactArg(harbour_native);
    run_harbour.addArtifactArg(harbour_wasm);
    run_harbour.addFileArg(b.path("scenarios/harbour/page.html"));
    run_harbour.addFileArg(b.path("scenarios/harbour/golden.txt"));
    run_harbour.addFileArg(b.path("LICENSE"));
    const harbour_page = run_harbour.addOutputFileArg("index.html");
    run_harbour.has_side_effects = true;
    const publish_harbour = b.addInstallFile(harbour_page, "harbour/index.html");
    b.step("harbour", "Verify, benchmark, and build the reference game's browser page").dependOn(&publish_harbour.step);

    // P47-01 (D-192): the Studio's wasm module. Studio code outside src/ against the engine
    // built for wasm, like the Harbour; `tools/build_studio.py` embeds it in site/studio.html.
    const studio_wasm = b.addExecutable(.{
        .use_llvm = true,
        .name = "bespoke-studio",
        .root_module = b.createModule(.{
            .root_source_file = b.path("studio/wasm.zig"),
            .target = wasm_target,
            .optimize = .ReleaseSmall,
            .strip = true,
        }),
    });
    studio_wasm.root_module.addImport("bespoke", wasm_bespoke);
    studio_wasm.entry = .disabled;
    studio_wasm.rdynamic = true;
    // A check builds a scratch World and compiler state on the stack, as the runtime does.
    studio_wasm.stack_size = WASM_STACK_BYTES;
    const install_studio = b.addInstallArtifact(studio_wasm, .{});
    // P47-06 (D-195): the play module, a second module so a game that fails takes down only
    // the play window. The engine's browser runtime with one deck that loads a package the
    // page hands it; the Studio module builds that package.
    const play_wasm = b.addExecutable(.{
        .use_llvm = true,
        .name = "bespoke-play",
        .root_module = b.createModule(.{
            .root_source_file = b.path("studio/play.zig"),
            .target = wasm_target,
            .optimize = .ReleaseSmall,
            .strip = true,
        }),
    });
    play_wasm.root_module.addImport("bespoke", wasm_bespoke);
    play_wasm.entry = .disabled;
    play_wasm.rdynamic = true;
    // The runtime is returned by value on start, as in every browser module.
    play_wasm.stack_size = WASM_STACK_BYTES;
    const install_play = b.addInstallArtifact(play_wasm, .{});
    const studio_step = b.step("studio", "Build the Studio's WebAssembly modules (bespoke-studio.wasm, bespoke-play.wasm)");
    studio_step.dependOn(&install_studio.step);
    studio_step.dependOn(&install_play.step);
}

/// The code-drawn backdrops committed for the Studio's examples (P50-02), written by
/// `tools/build_examples.py --snapshots`.
const STUDIO_SNAPSHOTS = [_][]const u8{};
