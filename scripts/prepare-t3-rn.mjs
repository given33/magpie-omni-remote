#!/usr/bin/env node
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const hostRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const lock = JSON.parse(fs.readFileSync(path.join(hostRoot, "scripts/t3-rn-lock.json"), "utf8"));
const args = new Set(process.argv.slice(2));
for (const argument of args) {
  assert(["--check-only", "--print-mobile-dir", "--prepare-bundle-only"].includes(argument), `Unknown argument: ${argument}`);
}
const checkOnly = args.has("--check-only");
const printMobile = args.has("--print-mobile-dir");
const bundleOnly = args.has("--prepare-bundle-only");
assert(!(checkOnly && bundleOnly), "--check-only cannot write a bundle configuration");
const log = (message) => { if (!printMobile) console.log(`[t3-rn] ${message}`); };

function command(program, arguments_, cwd, inherit = false) {
  if (process.platform === "win32" && program === "pnpm") {
    // Resolve the installed JS launcher rather than invoking a .cmd shell with argv.
    const candidates = command("where.exe", ["pnpm.cmd"], cwd).split(/\r?\n/);
    const launcher = candidates.map((file) => path.join(path.dirname(file), "node_modules/pnpm/bin/pnpm.cjs"))
      .find((file) => fs.existsSync(file));
    if (launcher) return command(process.execPath, [launcher, ...arguments_], cwd, inherit);
    const require = createRequire(path.join(cwd, "package.json"));
    try { return command(process.execPath, [require.resolve("pnpm/bin/pnpm.cjs"), ...arguments_], cwd, inherit); }
    catch { throw new Error("Cannot resolve a pnpm JS launcher; install the locked pnpm toolchain."); }
  }
  const result = spawnSync(program, arguments_, {
    cwd,
    encoding: "utf8",
    stdio: inherit ? "inherit" : "pipe",
    maxBuffer: 8 * 1024 * 1024,
    env: { ...process.env, EXPO_NO_DOTENV: "1" },
  });
  if (result.error || result.status !== 0) {
    throw new Error(`${program} ${arguments_[0]} failed (exit ${result.status ?? "unavailable"})`);
  }
  return (result.stdout ?? "").trim();
}

function locateSource() {
  const explicit = process.env.T3_RN_SOURCE_DIR
    ?? (process.env.T3_RN_MOBILE_DIR ? path.resolve(process.env.T3_RN_MOBILE_DIR, "../..") : undefined);
  const candidates = explicit ? [explicit] : [
    path.join(hostRoot, ".dev/t3code"),
    path.resolve(hostRoot, "../t3code"),
  ];
  const source = candidates.find((candidate) => fs.existsSync(path.join(candidate, "apps/mobile/package.json")));
  assert(source, "T3 source missing. Set T3_RN_SOURCE_DIR or T3_RN_MOBILE_DIR to a pinned given33/t3code checkout.");
  return fs.realpathSync(source);
}

function validateLock(source) {
  assert.equal(lock.repository, "given33/t3code", "Unexpected RN repository");
  assert.match(lock.commit, /^[0-9a-f]{40}$/, "RN lock must contain a full commit SHA");
  assert.equal(lock.iosDeploymentTarget, "18.0");
  const sha = command("git", ["rev-parse", "HEAD"], source);
  assert.equal(sha, lock.commit, "T3 source HEAD differs from scripts/t3-rn-lock.json; check out the pinned revision first.");
  log(`Pinned ${lock.repository}@${sha}`);
}

function validateModules(mobile) {
  const manifest = JSON.parse(fs.readFileSync(path.join(mobile, "package.json"), "utf8"));
  const required = lock.requiredNativeModules;
  const excluded = lock.excludedNativeModules;
  assert(Array.isArray(required) && Array.isArray(excluded));
  assert.equal(new Set(required).size, required.length);
  assert.equal(new Set(excluded).size, excluded.length);
  for (const name of required) {
    assert(!excluded.includes(name), `Module is both required and excluded: ${name}`);
    assert(name === "react-native-webview"
      ? manifest.dependencies[name]
      : fs.existsSync(path.join(mobile, "modules", name)), `Required native module missing: ${name}`);
  }
  for (const name of ["@clerk/expo", "@clerk/expo-native-components", "expo-widgets", "t3-agent-notifications", "t3-subscription-widget", "t3-widget-expiry"]) {
    assert(excluded.includes(name), `Required native exclusion missing: ${name}`);
  }
  for (const [name, version] of Object.entries(lock.versions)) {
    assert.equal(manifest.dependencies[name], version, `Unexpected native version: ${name}`);
  }
  for (const input of lock.requiredCodegenInputs) {
    assert(fs.existsSync(path.join(mobile, input)), `Required checked-in native/codegen input missing: ${input}`);
  }
  for (const entry of ["index.magpie.ts", "metro.magpie.config.js", "src/MagpieSessionsRoot.tsx", "src/features/cloud/CloudAuthProvider.magpie.tsx"]) {
    assert(fs.existsSync(path.join(mobile, entry)), `Embedded source missing: ${entry}. D must pin the integrated RN commit.`);
  }
  log(`Native inventory verified: ${required.length} required, ${excluded.length} excluded; Hermes/Nitro inputs present`);
}

function nativeSymlinks(source) {
  const entries = command("git", ["ls-files", "--stage", "--", "apps/mobile"], source).split("\n");
  return entries.filter((entry) => entry.startsWith("120000 ")).map((entry) => {
    const relative = entry.slice(entry.indexOf("\t") + 1);
    const target = command("git", ["show", `HEAD:${relative}`], source);
    const filename = path.join(source, relative);
    const resolved = path.resolve(path.dirname(filename), target);
    const withinSource = path.relative(source, resolved);
    assert(!withinSource.startsWith("..") && !path.isAbsolute(withinSource), `Native symlink escapes source: ${relative}`);
    assert(fs.existsSync(resolved), `Native symlink target missing: ${relative}`);
    return { filename, relative, target, resolved };
  });
}

function restoreFlattenedSymlinks(links) {
  for (const { filename, relative, target, resolved } of links) {
    if (fs.lstatSync(filename).isSymbolicLink()) continue;
    const contents = fs.readFileSync(filename);
    if (contents.toString("utf8").trim() !== target) {
      assert(contents.equals(fs.readFileSync(resolved)), `Refusing to overwrite edited native symlink: ${relative}`);
      continue;
    }
    if (process.platform === "win32") {
      // Git for Windows may materialize a symlink as its one-line target path.
      fs.copyFileSync(resolved, filename);
    } else {
      const temporary = `${filename}.magpie-symlink-${process.pid}`;
      try {
        fs.symlinkSync(target, temporary);
        fs.renameSync(temporary, filename);
      } finally {
        if (fs.existsSync(temporary) || fs.lstatSync(temporary, { throwIfNoEntry: false })) fs.unlinkSync(temporary);
      }
    }
    log(`Restored native symlink: ${relative}`);
  }
}

function validateAutolinking(mobile) {
  const executable = path.join(mobile, "node_modules/expo/bin/autolinking");
  if (!fs.existsSync(executable)) {
    log("Native graph resolution deferred until dependencies are installed");
    return;
  }
  const names = new Set();
  for (const [mode, platform] of [["resolve", "apple"], ["react-native-config", "ios"]]) {
    const result = JSON.parse(command(process.execPath, [
      executable, mode, "--json", "--platform", platform, "--project-root", mobile,
      ...(mode === "react-native-config" ? ["--source-dir", hostRoot] : []),
      "--exclude", ...lock.excludedNativeModules,
    ], mobile));
    const resolved = mode === "resolve"
      ? result.modules.map((module) => module.packageName)
      : Object.keys(result.dependencies);
    for (const name of resolved) {
      assert(!lock.excludedNativeModules.includes(name), `Excluded native module linked: ${name}`);
      names.add(name);
    }
  }
  for (const name of lock.requiredNativeModules) {
    const manifest = path.join(mobile, "modules", name, "package.json");
    const packageName = fs.existsSync(manifest) ? JSON.parse(fs.readFileSync(manifest, "utf8")).name : name;
    assert(names.has(packageName), `Required native module not autolinked: ${name}`);
  }
  log(`Resolved Expo/RN native graphs: all ${lock.requiredNativeModules.length} required modules retained, all exclusions absent`);
}

function prepareBundleRoot(mobile) {
  // Expo CLI must not evaluate the standalone app.config.ts (it loads repo .env
  // explicitly). This tiny generated app shares the existing Metro config and
  // dependencies without copying any monorepo source or node_modules.
  const bundleRoot = path.join(mobile, ".generated/magpie-bundle");
  fs.mkdirSync(bundleRoot, { recursive: true });
  const app = {
    name: "Magpie Omni Remote", slug: "magpie-omni", version: "0.2.0",
    sdkVersion: "58.0.0", jsEngine: "hermes", platforms: ["ios"],
    scheme: "magpieomni",
    ios: { bundleIdentifier: "app.magpieomni.remote" },
    experiments: { reactCompiler: true },
  };
  fs.writeFileSync(path.join(bundleRoot, "app.json"), JSON.stringify({ expo: app }, null, 2) + "\n");
  fs.writeFileSync(path.join(bundleRoot, "package.json"), JSON.stringify({
    name: "magpie-sessions-bundle", private: true, version: "0.0.0", main: "index.magpie.ts",
    dependencies: { expo: lock.versions.expo, "react-native": lock.versions["react-native"] },
  }, null, 2) + "\n");
  fs.writeFileSync(path.join(bundleRoot, "index.magpie.ts"), 'import "../../index.magpie";\n');
  fs.writeFileSync(path.join(bundleRoot, "babel.config.js"), 'module.exports = { presets: [["babel-preset-expo", { unstable_transformImportMeta: true }]] };\n');
  const modules = path.join(bundleRoot, "node_modules");
  const target = path.join(mobile, "node_modules");
  if (!fs.lstatSync(modules, { throwIfNoEntry: false })) {
    fs.symlinkSync(target, modules, process.platform === "win32" ? "junction" : "dir");
  }
  assert.equal(fs.realpathSync(modules), fs.realpathSync(target), "Unexpected generated node_modules link");
  log("Prepared isolated Magpie Expo config (standalone app.config.ts is not evaluated)");
}

function validateToolchain(source) {
  const manifest = JSON.parse(fs.readFileSync(path.join(source, "package.json"), "utf8"));
  assert.equal(manifest.engines.node, lock.node, "Node pin differs from the RN checkout");
  assert.equal(manifest.packageManager, `pnpm@${lock.pnpm}`, "pnpm pin differs from the RN checkout");
  const pnpmVersion = command("pnpm", ["--version"], source);
  // Report both versions before failing so a dry run cannot imply installation readiness.
  log(`Toolchain: Node ${process.versions.node} (requires ${lock.node}), pnpm ${pnpmVersion} (requires ${lock.pnpm})`);
  assert.equal(process.versions.node, lock.node, "Node version mismatch; use the locked toolchain.");
  assert.equal(pnpmVersion, lock.pnpm, "pnpm version mismatch; use the locked toolchain.");
}

try {
  const source = locateSource();
  const mobile = path.join(source, "apps/mobile");
  validateLock(source);
  if (printMobile) {
    console.log(mobile);
  } else {
    log(`Source: ${source}`);
    validateModules(mobile);
    const links = nativeSymlinks(source);
    log(`Verified ${links.length} native git symlink target(s)`);
    validateToolchain(source);
    if (checkOnly) {
      validateAutolinking(mobile);
      log("Check only: no installs, generated files or source mutations performed");
    } else if (bundleOnly) {
      prepareBundleRoot(mobile);
    } else {
      command("pnpm", ["install", "--frozen-lockfile"], source, true);
      restoreFlattenedSymlinks(links);
      command("pnpm", ["--filter", "@t3tools/mobile", "run", "generate"], source, true);
      command("pnpm", ["--filter", "@t3tools/mobile", "run", "generate:nitro"], source, true);
      validateModules(mobile);
      validateAutolinking(mobile);
      prepareBundleRoot(mobile);
      log(`Ready. Export T3_RN_MOBILE_DIR=${mobile}; run xcodegen generate and bundle exec pod install in Magpie.`);
    }
  }
} catch (error) {
  // Tool output is intentionally not dumped: package managers may print private registry settings.
  console.error(`[t3-rn] ${error.message}`);
  process.exitCode = 1;
}
