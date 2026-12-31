const std = @import("std");

const kernel_files = [_][]const u8{ "occt", "tools", "mesh" };
const triples = [_][]const u8{
    "x86_64-linux-gnu.2.28", "aarch64-linux-gnu.2.28", "riscv64-linux-gnu.2.28",
    "x86_64-macos.11.0",     "aarch64-macos.11.0",     "x86_64-windows-gnu",
    "aarch64-windows-gnu",   "x86-windows-gnu",
};
const Arch = struct { []const u8, std.Target.Cpu.Arch };
const zdos_arches = [_]Arch{ .{ "x86_64", .x86_64 }, .{ "arm64", .aarch64 }, .{ "riscv64", .riscv64 }, .{ "x86", .x86 } };
const web_triple = "wasm32-wasi";
const web_target: std.Target.Query = .{ .cpu_arch = .wasm32, .os_tag = .wasi, .cpu_features_add = std.Target.wasm.featureSet(&.{ .exception_handling, .simd128, .bulk_memory, .nontrapping_fptoint, .sign_ext, .mutable_globals }) };
var vizor: []const u8 = "";
const occt_version = "8.0.2";
const version = blk: {
    @setEvalBranchQuota(100000);
    const text = @embedFile("src/settings.zig");
    const from_ = std.mem.indexOf(u8, text, "pub const version = \"").? + 21;
    break :blk text[from_..std.mem.indexOfScalarPos(u8, text, from_, '"').?];
};

pub fn build(b: *std.Build) void {
    const query = b.standardTargetOptionsQueryOnly(.{});
    const optimize = b.option(std.builtin.OptimizeMode, "optimize", "ReleaseFast by default") orelse .ReleaseFast;
    const basicz = b.pathFromRoot(b.option([]const u8, "basicz", "Basicz sources (../basicz by default)") orelse "../basicz");
    vizor = b.pathFromRoot(b.option([]const u8, "vizor", "3Dvizor sources, for its model formats (../3Dvizor by default)") orelse "../3Dvizor");
    if (b.dest_dir == null and std.mem.eql(u8, b.install_prefix, b.pathFromRoot("zig-out"))) b.resolveInstallPrefix(b.pathFromRoot("build"), .{});
    const packages = if (std.mem.eql(u8, b.install_prefix, b.pathFromRoot("build"))) "../dist" else "dist";

    const one = b.user_input_options.contains("target");
    const own = if (query.isNative()) nativeTriple(b) else query.zigTriple(b.allocator) catch @panic("OOM");
    const exe = program(b, basicz, own, optimize);

    const here = b.step("native", "Only the program for the current system");
    here.dependOn(&installed(b, exe, .prefix).step);
    here.dependOn(ready(b, own));

    const systems = [_]*std.Build.Step{
        b.step("linux", "CADZ for Linux"),
        b.step("mac", "CADZ for macOS"),
        b.step("windows", "CADZ for Windows"),
    };
    const dist = b.step("dist", "Pack CADZ for every system but the web, and the OCCT source, in dist/ (tar, zip, sha256sum)");
    const packer = Packer.init(b, packages);
    var last: ?*std.Build.Step = null;
    for (triples) |t| {
        if (!built(b, t)) {
            dist.dependOn(ready(b, t));
            continue;
        }
        const step = for (systems) |s| {
            if (std.mem.indexOf(u8, t, s.name) != null) break s;
        } else unreachable;
        const made = if (std.mem.eql(u8, t, own) and optimize == .ReleaseFast) exe else program(b, basicz, t, .ReleaseFast);
        place(b, step, made, systemOf(b, made));
        const package = b.fmt("cadz-{s}-{s}", .{ version, systemOf(b, made) });
        const pack = packer.pack(package, made.rootModuleTarget().os.tag == .windows);
        place(b, pack, made, b.fmt("{s}/{s}", .{ packages, package }));
        last = pack;
        pack.dependOn(&b.addInstallFile(b.path("README.md"), b.fmt("{s}/{s}/README.md", .{ packages, package })).step);
    }
    const zdos_home = b.pathFromRoot(b.option([]const u8, "zdos", "ZDOS sources (../zdos by default)") orelse "../zdos");
    const zdos = b.step("zdos", "Build CADZ.APP for ZDOS, on every processor");
    for (zdos_arches) |a| {
        const t = b.fmt("zdos-{s}", .{a[0]});
        const one_arch = b.step(t, b.fmt("CADZ.APP for {s}", .{a[0]}));
        if (!built(b, t)) {
            one_arch.dependOn(ready(b, t));
            dist.dependOn(ready(b, t));
            continue;
        }
        const app = zdosApp(b, basicz, zdos_home, a, optimize);
        const dir = b.fmt("{s}-zdos", .{@tagName(a[1])});
        one_arch.dependOn(&b.addInstallFile(app, b.fmt("{s}/CADZ.APP", .{dir})).step);
        papers(b, one_arch, dir);
        zdos.dependOn(one_arch);
        const package = b.fmt("cadz-{s}-{s}", .{ version, dir });
        const pack = packer.pack(package, true);
        const into = b.fmt("{s}/{s}", .{ packages, package });
        pack.dependOn(&b.addInstallFile(app, b.fmt("{s}/CADZ.APP", .{into})).step);
        pack.dependOn(&b.addInstallFile(b.path("README.md"), b.fmt("{s}/README.md", .{into})).step);
        papers(b, pack, into);
        last = pack;
    }
    const with_zdos = zdos.dependencies.items.len > 0;
    if (!with_zdos) zdos.dependOn(ready(b, "zdos-x86_64"));
    packer.source(last);
    dist.dependOn(packer.sumsFile());
    for (systems) |s| if (s.dependencies.items.len == 0) s.dependOn(&b.addFail(b.fmt("no OCCT for {s} yet: run ./occt.sh SYSTEM first (see README.md)", .{s.name})).step);

    if (one) {
        place(b, b.getInstallStep(), exe, systemOf(b, exe));
        b.getInstallStep().dependOn(ready(b, own));
    } else {
        b.getInstallStep().dependOn(here);
        for (systems) |s| if (s.dependencies.items[0].id != .fail) b.getInstallStep().dependOn(s);
        if (with_zdos) b.getInstallStep().dependOn(zdos);
    }

    const web = b.step("web", "CADZ for a browser, into build/web/: a folder for a web server");
    webPage(b, web, basicz, "web");
    if (!one and built(b, web_triple)) b.getInstallStep().dependOn(web);
    const serve = b.addRunArtifact(b.addExecutable(.{ .name = "serve", .root_source_file = from(b, basicz, "src/web/serve.zig"), .target = b.graph.host }));
    serve.addArg(b.getInstallPath(.{ .custom = "web" }, ""));
    if (b.args) |args| serve.addArgs(args);
    serve.step.dependOn(web);
    b.step("web-run", "The same, at http://localhost:8080 (-- another port)").dependOn(&serve.step);

    const target = exe.root_module.resolved_target.?;
    const kernel = kernelLibrary(b, target);
    const host = hostModule(b, basicz, target, optimize);
    const occt = library(b, own);
    const check = b.addExecutable(.{ .name = "cadz-check", .root_module = module(b, "src/main.zig", target, .Debug, kernel, occt, host) });
    b.step("check", "Only see whether it compiles").dependOn(&check.step);

    const run = b.addRunArtifact(exe);
    if (b.args) |args| run.addArgs(args);
    b.step("run", "Run cadz (zig build run -- part.step)").dependOn(&run.step);

    const tests = b.addTest(.{ .root_module = module(b, "src/tests.zig", target, optimize, kernel, occt, host) });
    for ([_][]const u8{ "mono", "sans" }) |f| tests.root_module.addAnonymousImport(f, .{ .root_source_file = .{ .cwd_relative = b.fmt("{s}/src/fonts/{s}.ttf", .{ basicz, f }) } });
    b.step("test", "Run the tests").dependOn(&b.addRunArtifact(tests).step);
    const trials = b.addExecutable(.{ .name = "trials", .root_module = module(b, "src/trials.zig", target, optimize, kernel, occt, host) });
    b.step("trials", "Random shapes under fillets, shells and sweeps: build/test/trials FIRST COUNT").dependOn(&b.addInstallArtifact(trials, .{ .dest_dir = .{ .override = .{ .custom = "test" } } }).step);
    b.step("test-exe", "Build the tests as build/test/test").dependOn(&b.addInstallArtifact(tests, .{ .dest_dir = .{ .override = .{ .custom = "test" } } }).step);
}

fn library(b: *std.Build, triple: []const u8) []const u8 {
    return b.fmt("build/occt/{s}/libocct.a", .{triple});
}
fn built(b: *std.Build, triple: []const u8) bool {
    std.fs.cwd().access(b.pathFromRoot(library(b, triple)), .{}) catch return false;
    return true;
}
fn ready(b: *std.Build, triple: []const u8) *std.Build.Step {
    if (built(b, triple)) return &b.addWriteFiles().step;
    return &b.addFail(b.fmt("{s} is missing: run ./occt.sh {s} first", .{ library(b, triple), triple })).step;
}

fn webPage(b: *std.Build, step: *std.Build.Step, basicz: []const u8, dir: []const u8) void {
    if (!built(b, web_triple)) return step.dependOn(ready(b, web_triple));
    const target = b.resolveTargetQuery(web_target);
    const exe = b.addExecutable(.{ .name = "cadz", .root_module = module(b, "src/main.zig", target, .ReleaseFast, kernelLibrary(b, target), library(b, web_triple), hostModule(b, basicz, target, .ReleaseFast)) });
    exe.stack_size = 32 << 20;
    exe.root_module.export_symbol_names = &.{ "basicz_room", "basicz_given" };
    const to: std.Build.InstallDir = .{ .custom = dir };
    // Compressed here: Cloudflare Pages takes no file over 25 MB
    const gzip = b.addSystemCommand(&.{ "gzip", "-9nc" });
    gzip.max_stdio_size = 25 << 20;
    gzip.addFileArg(exe.getEmittedBin());
    step.dependOn(&b.addInstallFileWithDir(gzip.captureStdOut(), to, "cadz.bin").step);

    var script = std.fs.cwd().readFileAlloc(b.allocator, b.pathJoin(&.{ basicz, "src/web/page.js" }), 1 << 20) catch return step.dependOn(&b.addFail("no page in Basicz: src/web/page.js").step);
    for ([_][2][]const u8{ .{ "fetch(program + '.wasm')", "fetch(program + '.bin')" }, .{ "new Response(counted,", "new Response(counted.pipeThrough(new DecompressionStream('gzip'))," } }) |r| {
        if (std.mem.count(u8, script, r[0]) != 1) return step.dependOn(&b.addFail("Basicz's page.js has changed: see webPage in build.zig").step);
        script = std.mem.replaceOwned(u8, b.allocator, script, r[0], r[1]) catch @panic("OOM");
    }
    step.dependOn(&b.addInstallFileWithDir(b.addWriteFiles().add("page.js", script), to, "page.js").step);

    var page = std.fs.cwd().readFileAlloc(b.allocator, b.pathJoin(&.{ basicz, "src/web/index.html" }), 1 << 20) catch return step.dependOn(&b.addFail("no page in Basicz: src/web/index.html").step);
    for ([_][2][]const u8{ .{ "$NAME", "CADZ" }, .{ "$PROGRAM", "cadz" }, .{ "$ICON", "icon.ico" } }) |r|
        page = std.mem.replaceOwned(u8, b.allocator, page, r[0], r[1]) catch @panic("OOM");
    step.dependOn(&b.addInstallFileWithDir(b.addWriteFiles().add("index.html", page), to, "index.html").step);
    step.dependOn(&b.addInstallFileWithDir(b.path("icon/cadz.ico"), to, "icon.ico").step);
    for ([_][]const u8{ "page.css", "worker.js", "sound.js", "_headers" }) |f|
        step.dependOn(&b.addInstallFileWithDir(from(b, basicz, b.fmt("src/web/{s}", .{f})), to, f).step);
    papers(b, step, dir);
}

const kernel_flags = [_][]const u8{ "-std=c++17", "-O2", "-DNDEBUG", "-DOCCT_NO_DEPRECATED", "-DOCCT_STATIC_BUILD", "-D_USE_MATH_DEFINES", "-fno-sanitize=undefined" };
// As WASM in occt.sh
const web_flags = kernel_flags ++ [_][]const u8{ "-fwasm-exceptions", "-mllvm", "-wasm-enable-eh", "-Xclang", "-exception-model=wasm", "-D_REENTRANT", "-U_LIBCPP_HAS_NO_THREADS", "-D_LIBCPP_HAS_THREAD_API_PTHREAD", "-D_WASI_EMULATED_SIGNAL", "-D_WASI_EMULATED_PROCESS_CLOCKS", "-D_WASI_EMULATED_GETPID", "-D_WASI_EMULATED_MMAN" };

fn kernelLibrary(b: *std.Build, target: std.Build.ResolvedTarget) *std.Build.Step.Compile {
    const web = target.result.os.tag == .wasi;
    const kernel = b.addStaticLibrary(.{ .name = "cadz-kernel", .root_module = b.createModule(.{ .target = target, .optimize = .ReleaseFast, .strip = true, .link_libc = true, .link_libcpp = true }) });
    kernel.addSystemIncludePath(b.path("build/occt/include"));
    for (kernel_files) |f| kernel.addCSourceFile(.{ .file = b.path(b.fmt("src/kernel/{s}.cpp", .{f})), .flags = if (web) &web_flags else &kernel_flags });
    if (web) {
        kernel.addIncludePath(b.path("src/web"));
        kernel.addCSourceFile(.{ .file = b.path("src/web/lacking.cpp"), .flags = &web_flags });
        kernel.addCSourceFile(.{ .file = b.path("src/web/lacking.c"), .flags = &.{ "-D_WASI_EMULATED_SIGNAL", "-D_WASI_EMULATED_GETPID", "-D_WASI_EMULATED_PROCESS_CLOCKS" } });
    }
    return kernel;
}

fn program(b: *std.Build, basicz: []const u8, triple: []const u8, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const target = if (b.graph.host.result.os.tag.isBSD() and !b.graph.host.result.os.tag.isDarwin() and std.mem.eql(u8, triple, nativeTriple(b))) b.graph.host else b.resolveTargetQuery(std.Target.Query.parse(.{ .arch_os_abi = triple }) catch @panic("bad target"));
    const exe = b.addExecutable(.{ .name = "cadz", .root_module = module(b, "src/main.zig", target, optimize, kernelLibrary(b, target), library(b, triple), hostModule(b, basicz, target, optimize)) });
    if (target.result.os.tag == .windows) {
        exe.subsystem = .Windows;
        const files = b.addWriteFiles();
        _ = files.addCopyFile(b.path("icon/cadz.ico"), "cadz.ico");
        exe.addWin32ResourceFile(.{ .file = files.add("cadz.rc", "1 ICON \"cadz.ico\"\n") });
    }
    return exe;
}

fn installed(b: *std.Build, exe: *std.Build.Step.Compile, dir: std.Build.InstallDir) *std.Build.Step.InstallArtifact {
    return b.addInstallArtifact(exe, .{ .dest_dir = .{ .override = dir } });
}

const Packer = struct {
    b: *std.Build,
    folder: []const u8,
    sums: *std.Build.Step.Run,
    on_mac: bool,

    fn init(b: *std.Build, folder: []const u8) Packer {
        const on_mac = b.graph.host.result.os.tag == .macos;
        const sums = b.addSystemCommand(if (on_mac) &.{ "shasum", "-a", "256" } else &.{"sha256sum"});
        const p: Packer = .{ .b = b, .folder = folder, .sums = sums, .on_mac = on_mac };
        p.within(sums);
        return p;
    }
    fn within(p: Packer, run: *std.Build.Step.Run) void {
        run.setCwd(.{ .cwd_relative = p.b.getInstallPath(.{ .custom = p.folder }, "") });
        run.has_side_effects = true;
    }
    fn tar(p: Packer, archive: []const u8) *std.Build.Step.Run {
        const run = p.b.addSystemCommand(if (p.on_mac) &.{ "tar", "--uid", "0", "--gid", "0", "--numeric-owner", "--no-mac-metadata" } else &.{ "tar", "--owner=0", "--group=0", "--numeric-owner" });
        if (p.on_mac) run.setEnvironmentVariable("COPYFILE_DISABLE", "1");
        run.addArgs(&.{ "-czf", archive });
        return run;
    }
    fn add(p: Packer, run: *std.Build.Step.Run, archive: []const u8) void {
        p.within(run);
        p.sums.addArg(archive);
        p.sums.step.dependOn(&run.step);
    }
    fn pack(p: Packer, package: []const u8, zip: bool) *std.Build.Step {
        const archive = p.b.fmt("{s}{s}", .{ package, if (zip) ".zip" else ".tar.gz" });
        const run = if (zip) p.b.addSystemCommand(&.{ "zip", "-qrFS", archive }) else p.tar(archive);
        run.addArg(package);
        p.add(run, archive);
        const remove = p.b.addRemoveDirTree(.{ .cwd_relative = p.b.getInstallPath(.{ .custom = p.folder }, package) });
        remove.step.dependOn(&run.step);
        p.sums.step.dependOn(&remove.step);
        return &run.step;
    }
    fn source(p: Packer, after: ?*std.Build.Step) void {
        const env = &p.b.graph.env_map;
        const home = env.get("OCCT") orelse if (env.get("ZDOS_PORTS_SRC")) |d| p.b.pathJoin(&.{ d, "OCCT" }) else {
            p.sums.step.dependOn(&p.b.addFail("set OCCT or ZDOS_PORTS_SRC: the packages need the OCCT source beside them").step);
            return;
        };
        const archive = "occt-" ++ occt_version ++ "-source.tar.gz";
        const run = p.tar(archive);
        const name = std.fs.path.basename(home);
        const changed = "src/ModelingData/TKGeomBase/Extrema/Extrema_GGExtPC.hxx";
        const own = p.b.addWriteFiles();
        _ = own.addCopyFile(p.b.path("build/occt/include/Extrema_GGExtPC.hxx"), p.b.pathJoin(&.{ name, changed }));
        if (!p.on_mac) run.addArg("--anchored");
        run.addArg(p.b.fmt("--exclude={s}{s}/{s}", .{ if (p.on_mac) "^" else "", name, changed }));
        run.addArg("-C");
        run.addDirectoryArg(own.getDirectory());
        run.addArg(p.b.fmt("./{s}/{s}", .{ name, changed }));
        run.addArgs(&.{ "-C", std.fs.path.dirname(home) orelse "." });
        for ([_][]const u8{ "CMakeLists.txt", "LICENSE_LGPL_21.txt", "OCCT_LGPL_EXCEPTION.txt", "README.md", "adm", "resources", "src" }) |n| run.addArg(p.b.pathJoin(&.{ name, n }));
        run.step.dependOn(after orelse return);
        p.add(run, archive);
    }
    fn sumsFile(p: Packer) *std.Build.Step {
        return &p.b.addInstallFileWithDir(p.sums.captureStdOut(), .{ .custom = p.folder }, "SHA256SUMS").step;
    }
};

fn systemOf(b: *std.Build, exe: *std.Build.Step.Compile) []const u8 {
    const t = exe.rootModuleTarget();
    return b.fmt("{s}-{s}", .{ @tagName(t.cpu.arch), @tagName(t.os.tag) });
}
fn place(b: *std.Build, step: *std.Build.Step, exe: *std.Build.Step.Compile, dir: []const u8) void {
    const t = exe.rootModuleTarget();
    step.dependOn(&installed(b, exe, .{ .custom = dir }).step);
    papers(b, step, dir);
    if (!t.os.tag.isDarwin()) return;
    const app: std.Build.InstallDir = .{ .custom = b.fmt("{s}/CADZ.app/Contents", .{dir}) };
    const list = std.mem.replaceOwned(u8, b.allocator, @embedFile("icon/Info.plist"), "$VERSION", version) catch @panic("OOM");
    step.dependOn(&b.addInstallFileWithDir(b.addWriteFiles().add("Info.plist", list), app, "Info.plist").step);
    step.dependOn(&b.addInstallFileWithDir(b.path("icon/cadz.icns"), app, "Resources/cadz.icns").step);
    step.dependOn(&b.addInstallFileWithDir(exe.getEmittedBin(), app, "MacOS/cadz").step);
}

fn papers(b: *std.Build, step: *std.Build.Step, dir: []const u8) void {
    step.dependOn(&b.addInstallFile(b.path("LICENSE.txt"), b.fmt("{s}/LICENSE.txt", .{dir})).step);
    step.dependOn(&b.addInstallDirectory(.{ .source_dir = b.path("docs"), .install_dir = .{ .custom = dir }, .install_subdir = "docs" }).step);
}

fn nativeTriple(b: *std.Build) []const u8 {
    const t = b.graph.host.result;
    return b.fmt("{s}-{s}{s}", .{ @tagName(t.cpu.arch), @tagName(t.os.tag), if (t.os.tag == .linux) "-gnu.2.28" else "" });
}

fn module(b: *std.Build, root: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, kernel: *std.Build.Step.Compile, occt: []const u8, host: *std.Build.Module) *std.Build.Module {
    const m = b.createModule(.{ .root_source_file = b.path(root), .target = target, .optimize = optimize, .strip = optimize == .ReleaseFast, .link_libc = true, .link_libcpp = target.result.os.tag != .wasi });
    m.addImport("host", host);
    m.addAnonymousImport("icon", .{ .root_source_file = b.path("icon/cadz.ico") });
    m.addImport("basicz", host.import_table.get("basicz").?);
    m.addImport("models", modelsModule(b, host.import_table.get("basicz").?));
    m.addIncludePath(b.path("src/kernel"));
    m.linkLibrary(kernel);
    m.addObjectFile(b.path(occt));
    if (target.result.os.tag == .wasi) {
        m.addObjectFile(b.path("build/occt/" ++ web_triple ++ "/libcxx.a"));
        for ([_][]const u8{ "wasi-emulated-signal", "wasi-emulated-process-clocks", "wasi-emulated-getpid", "wasi-emulated-mman" }) |l| m.linkSystemLibrary(l, .{});
    }
    if (target.result.os.tag == .windows) for ([_][]const u8{ "user32", "gdi32", "winmm", "shell32", "advapi32", "ws2_32", "psapi", "ole32" }) |l| m.linkSystemLibrary(l, .{});
    return m;
}

fn zdosApp(b: *std.Build, basicz: []const u8, home: []const u8, arch: Arch, optimize: std.builtin.OptimizeMode) std.Build.LazyPath {
    const cpu = b.fmt("--arch={s}", .{arch[0]});
    const cc = b.pathJoin(&.{ home, "sdk/bin/zdos-cc" });
    const cxx = b.pathJoin(&.{ home, "sdk/bin/zdos-c++" });
    var query: std.Target.Query = .{ .cpu_arch = arch[1], .os_tag = .freestanding };
    if (arch[1] == .x86) query.cpu_model = .{ .explicit = &std.Target.x86.cpu.i686 };
    const target = b.resolveTargetQuery(query);

    const files = b.addWriteFiles();
    const root = files.addCopyFile(b.path("src/zdos/host.zig"), "host.zig");
    _ = files.addCopyFile(.{ .cwd_relative = b.pathJoin(&.{ basicz, "src/host/winreg.zig" }) }, "winreg.zig");
    _ = files.addCopyDirectory(.{ .cwd_relative = b.pathJoin(&.{ basicz, "src/fonts" }) }, "fonts", .{});
    const host = b.createModule(.{ .root_source_file = root, .target = target, .optimize = optimize });
    host.addImport("basicz", languageModule(b, basicz, target, optimize));

    const main = b.addObject(.{ .name = "cadz", .root_module = b.createModule(.{ .root_source_file = b.path("src/main.zig"), .target = target, .optimize = optimize, .strip = true, .pic = true, .red_zone = if (arch[1] == .x86_64) false else null, .stack_check = false, .stack_protector = false }) });
    main.root_module.addImport("host", host);
    main.root_module.addAnonymousImport("icon", .{ .root_source_file = b.path("icon/cadz.ico") });
    main.root_module.addImport("basicz", host.import_table.get("basicz").?);
    main.root_module.addImport("models", modelsModule(b, host.import_table.get("basicz").?));
    main.root_module.addIncludePath(b.path("src/kernel"));
    main.root_module.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ home, "sdk/compat" }) });

    var objects: [kernel_files.len]std.Build.LazyPath = undefined;
    for (kernel_files, &objects) |f, *o| {
        const kernel = b.addSystemCommand(&.{ cxx, cpu, "-std=c++17", "-O2", "-w", "-DNDEBUG", "-DOCCT_NO_DEPRECATED", "-DOCCT_STATIC_BUILD", "-DOCCT_CLOCALE_POSIX2008", "-ffunction-sections", "-fdata-sections", "-fno-sanitize=undefined" });
        kernel.addPrefixedDirectoryArg("-I", b.path("build/occt/include"));
        kernel.addArg("-c");
        kernel.addFileArg(b.path(b.fmt("src/kernel/{s}.cpp", .{f})));
        kernel.addArg("-o");
        o.* = kernel.addOutputFileArg(b.fmt("{s}.o", .{f}));
        for ([_][]const u8{ "occt.h", "inner.hpp" }) |h| kernel.addFileInput(b.path(b.fmt("src/kernel/{s}", .{h})));
    }

    const glue = b.addSystemCommand(&.{ cc, cpu, "-O2", "-c" });
    glue.addFileArg(b.path("src/zdos/glue.c"));
    glue.addArg("-o");
    const glue_o = glue.addOutputFileArg("glue.o");

    const link = b.addSystemCommand(&.{ cxx, cpu, "--win32-libs" });
    link.addArtifactArg(main);
    link.addFileArg(glue_o);
    for (objects) |o| link.addFileArg(o);
    link.addFileArg(b.path(library(b, b.fmt("zdos-{s}", .{arch[0]}))));
    link.addArg("-o");
    return link.addOutputFileArg("CADZ.APP");
}

fn hostModule(b: *std.Build, basicz: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const language = languageModule(b, basicz, target, optimize);
    const files = b.addWriteFiles();
    _ = files.addCopyDirectory(from(b, basicz, "src/host"), "host", .{});
    _ = files.addCopyDirectory(from(b, basicz, "src/fonts"), "fonts", .{});
    _ = files.add("synth/gm.sf2", "");
    if (target.result.os.tag == .wasi) _ = files.addCopyDirectory(from(b, basicz, "src/web"), "web", .{ .include_extensions = &.{".zig"} });
    const host = b.createModule(.{ .root_source_file = files.addCopyFile(b.path(if (target.result.os.tag == .wasi) "src/web/host.zig" else "src/host.zig"), "host.zig"), .target = target, .optimize = optimize, .link_libc = true });
    host.addImport("basicz", language);
    host.addCSourceFile(.{ .file = b.path("src/silent.c") });
    return host;
}

fn from(b: *std.Build, dir: []const u8, file: []const u8) std.Build.LazyPath {
    return .{ .cwd_relative = b.pathJoin(&.{ dir, file }) };
}
fn modelsModule(b: *std.Build, language: *std.Build.Module) *std.Build.Module {
    const files = b.addWriteFiles();
    _ = files.addCopyDirectory(from(b, vizor, "src"), "src", .{ .include_extensions = &.{".zig"} });
    const root = files.add("models.zig", "pub const convert = @import(\"src/convert.zig\");\npub const scene = @import(\"src/scene.zig\");\n");
    const engine = b.createModule(.{ .root_source_file = files.add("engine.zig", "pub const bz = @import(\"language\");\n") });
    engine.addImport("language", language);
    const models = b.createModule(.{ .root_source_file = root, .target = language.resolved_target, .optimize = language.optimize });
    models.addImport("basicz", engine);
    return models;
}
fn languageModule(b: *std.Build, basicz: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const xfile = b.createModule(.{ .root_source_file = from(b, basicz, "src/d3dxof/file.zig"), .target = target, .optimize = optimize });
    const model = b.createModule(.{ .root_source_file = from(b, basicz, "src/d3d/model.zig"), .target = target, .optimize = optimize });
    model.addImport("xfile", xfile);
    const jpeg = b.createModule(.{ .root_source_file = from(b, basicz, "src/zjpeg/root.zig"), .target = target, .optimize = optimize });
    const language = b.createModule(.{ .root_source_file = from(b, basicz, "src/basicz/basicz.zig"), .target = target, .optimize = optimize });
    language.addImport("xfile", xfile);
    language.addImport("model", model);
    language.addImport("zjpeg", jpeg);
    return language;
}
