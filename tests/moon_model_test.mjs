import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const ROOT = path.resolve(import.meta.dirname, "..");

function loadMoonModel() {
  const src = fs.readFileSync(path.join(ROOT, "MoonModel.js"), "utf8").replace(/^\.pragma library\s*/m, "");
  const ctx = {};
  vm.createContext(ctx);
  vm.runInContext(src, ctx, { filename: "MoonModel.js" });
  return ctx;
}

const Model = loadMoonModel();

test("neutralizeMarkup escapes HTML/Qt rich text and strips control chars", () => {
  const out = Model.neutralizeMarkup("<b>Gaming\nRig</b> & 'PC\" <img src=x>", 120);
  assert.equal(out.includes("<"), false);
  assert.equal(out.includes(">"), false);
  assert.equal(out.includes("\n"), false);
  assert.equal(out.includes("&lt;b&gt;Gaming Rig&lt;/b&gt;"), true);
  assert.equal(out.includes("&amp;"), true);
});

test("sanitizeHostTarget accepts IPs/hostnames and rejects flag injection", () => {
  assert.equal(Model.sanitizeHostTarget("192.168.1.42"), "192.168.1.42");
  assert.equal(Model.sanitizeHostTarget("100.88.12.5"), "100.88.12.5");
  assert.equal(Model.sanitizeHostTarget("gaming.local"), "gaming.local");
  assert.equal(Model.sanitizeHostTarget("fe80::1"), "fe80::1");
  assert.equal(Model.sanitizeHostTarget("--resolution"), "");
  assert.equal(Model.sanitizeHostTarget("-flag"), "");
  assert.equal(Model.sanitizeHostTarget("host; id"), "");
  assert.equal(Model.sanitizeHostTarget(""), "");
});

test("profilePreset and resolveStreamSettings return valid presets and clamp custom values", () => {
  const disp = { available: true, width: 1920, height: 1200, refreshHz: 60 };
  const gaming = Model.resolveStreamSettings("gaming", {}, disp);
  assert.equal(gaming.resolution, "match");
  assert.equal(gaming.fps, 60);
  assert.equal(gaming.bitrateMbps, 80);
  assert.equal(gaming.displayMode, "borderless");
  assert.equal(gaming.captureSysKeys, "never");

  const hiDisp = { available: true, width: 2560, height: 1440, refreshHz: 144 };
  assert.equal(Model.profilePreset("gaming", hiDisp).fps, 120);

  const desktop = Model.resolveStreamSettings("desktop", {}, disp);
  assert.equal(desktop.yuv444, true);
  assert.equal(desktop.absoluteMouse, true);
  assert.equal(desktop.displayMode, "borderless");
  assert.equal(desktop.captureSysKeys, "never");

  const travel = Model.resolveStreamSettings("travel", {}, disp);
  assert.equal(travel.resolution, "1080p");
  assert.equal(travel.bitrateMbps, 15);
  assert.equal(travel.framePacing, true);
  assert.equal(travel.displayMode, "borderless");
  assert.equal(travel.captureSysKeys, "never");

  const custom = Model.resolveStreamSettings("custom", {
    resolution: "4k",
    fps: 999,
    bitrateMbps: 1,
    videoCodec: "AV1",
    hdr: true
  }, disp);
  assert.equal(custom.resolution, "4k");
  assert.equal(custom.fps, 144);
  assert.equal(custom.bitrateMbps, 5);
  assert.equal(custom.videoCodec, "AV1");
  assert.equal(custom.hdr, true);
});

test("buildMoonlightStreamArgs generates complete CLI argv and blocks invalid targets", () => {
  const disp = { available: true, width: 1920, height: 1200, refreshHz: 60 };
  const settings = Model.resolveStreamSettings("desktop", {}, disp);
  const argv = Model.buildMoonlightStreamArgs("/usr/bin/moonlight", "192.168.1.42", "Desktop", settings, disp);

  assert.equal(argv[0], "/usr/bin/moonlight");
  assert.equal(argv.includes("--resolution"), true);
  assert.equal(argv[argv.indexOf("--resolution") + 1], "1920x1200");
  assert.equal(argv[argv.indexOf("--bitrate") + 1], "40000");
  assert.equal(argv.includes("--yuv444"), true);
  assert.equal(argv.includes("--absolute-mouse"), true);
  assert.equal(argv.includes("--no-hdr"), true);
  assert.equal(argv[argv.length - 3], "stream");
  assert.equal(argv[argv.length - 2], "192.168.1.42");
  assert.equal(argv[argv.length - 1], "Desktop");

  assert.equal(Model.buildMoonlightStreamArgs("moonlight", "--bad", "Desktop", settings, disp).length, 0);
  assert.equal(Model.buildMoonlightStreamArgs("moonlight", "192.168.1.42", "", settings, disp).length, 0);

  // Flatpak argv prefix array support
  const flatpakArgv = Model.buildMoonlightStreamArgs(
    ["/usr/bin/flatpak", "run", "com.moonlight_stream.Moonlight"],
    "192.168.1.42",
    "Desktop",
    settings,
    disp
  );
  assert.equal(flatpakArgv[0], "/usr/bin/flatpak");
  assert.equal(flatpakArgv[1], "run");
  assert.equal(flatpakArgv[2], "com.moonlight_stream.Moonlight");
  assert.equal(flatpakArgv[flatpakArgv.length - 3], "stream");
});

test("resolveResumeTarget matches only paired hosts with valid app names", () => {
  const hosts = [
    { uuid: "u-1", name: "Gaming-Rig", paired: true, online: true },
    { uuid: "u-2", name: "Unpaired-PC", paired: false, online: true }
  ];
  const r1 = Model.resolveResumeTarget("u-1", "Desktop", hosts);
  assert.equal(r1.host.name, "Gaming-Rig");
  assert.equal(r1.appName, "Desktop");
  assert.equal(r1.online, true);
  assert.equal(Model.resolveResumeTarget("u-2", "Desktop", hosts), null);
  assert.equal(Model.resolveResumeTarget("missing", "Desktop", hosts), null);
  assert.equal(Model.resolveResumeTarget("u-1", "", hosts), null);
});

test("favorites toggle and sortAppsWithFavorites pin favorites to top", () => {
  const uuid = "host-1";
  let raw = "";
  raw = Model.toggleFavorite(raw, uuid, "Cyberpunk 2077");
  const favs = Model.parseFavorites(raw);
  const sorted = Model.sortAppsWithFavorites(
    [
      { id: "1", name: "Desktop", hdr: false },
      { id: "2", name: "Cyberpunk 2077", hdr: true },
      { id: "3", name: "Steam", hdr: false }
    ],
    uuid,
    favs
  );
  assert.equal(sorted[0].name, "Cyberpunk 2077");
  assert.equal(sorted[0].favorite, true);
  assert.equal(sorted[1].name, "Desktop");
  assert.equal(sorted[1].favorite, false);

  raw = Model.toggleFavorite(raw, uuid, "Cyberpunk 2077");
  assert.equal(raw, "");

  // Qt 6 QVariantList / QML sequence objects are array-like (not Array.isArray)
  const qmlLikeList = { 0: { id: "1", name: "Desktop", hdr: false }, length: 1 };
  const qmlSorted = Model.sortAppsWithFavorites(qmlLikeList, uuid, {});
  assert.equal(qmlSorted.length, 1);
  assert.equal(qmlSorted[0].name, "Desktop");
});

test("extractPairingPin detects 4-digit PINs from Moonlight stdout", () => {
  assert.equal(Model.extractPairingPin("Please enter the following PIN on the target PC: 4829"), "4829");
  assert.equal(Model.extractPairingPin("Pairing... Please enter '7391' on yann-machine."), "7391");
  assert.equal(Model.extractPairingPin("PIN: 0192"), "0192");
  assert.equal(Model.extractPairingPin("SDL Info: Using Wayland"), "");
});

test("buildSunshineUrl constructs strict HTTPS URLs and blocks injection", () => {
  assert.equal(Model.buildSunshineUrl("192.168.1.42", 47989, false), "https://192.168.1.42:47990/");
  assert.equal(Model.buildSunshineUrl("10.243.216.238", 47989, true), "https://10.243.216.238:47990/pin");
  assert.equal(Model.buildSunshineUrl("192.168.1.42", 48010, false), "https://192.168.1.42:48011/");
  assert.equal(Model.buildSunshineUrl("fe80::1", 47989, true), "https://[fe80::1]:47990/pin");
  assert.equal(Model.buildSunshineUrl("192.168.1.42/evil", 47989, false), "");
  assert.equal(Model.buildSunshineUrl("javascript:alert(1)", 47989, false), "");
  assert.equal(Model.buildSunshineUrl("--flag", 47989, false), "");
});

test("buildBarTooltip neutralizes dynamic host and app strings", () => {
  const tip = Model.buildBarTooltip(
    { streaming: true, hostName: "<b>Rig</b>", app: "<script>Game</script>" },
    [],
    { title: "MoonLens", streaming: "Streaming: %1", hint: "Click" }
  );
  assert.equal(tip.includes("<b"), false);
  assert.equal(tip.includes("<script"), false);
  assert.equal(tip.includes("&lt;b&gt;Rig&lt;/b&gt;"), true);
});

test("static QML safety audit: PlainText, neutralized tooltips, no shell commands", () => {
  const qmlFiles = ["BarWidget.qml", "MoonPanelContent.qml", "MoonlightIcon.qml"];
  for (const name of qmlFiles) {
    const src = fs.readFileSync(path.join(ROOT, name), "utf8");
    assert.equal(/\bText\s*\{/.test(src), false, `${name} must use PlainText instead of raw Text`);
    assert.equal(/["'](?:sh|bash)["']\s*,\s*["']-c["']/.test(src), false, `${name} must not run shell -c`);
    for (const line of src.split("\n")) {
      if (line.includes("tooltipText:")) {
        assert.equal(
          line.includes("neutralizeMarkup") || line.includes("buildBarTooltip"),
          true,
          `${name} tooltipText must neutralize markup: ${line.trim()}`
        );
      }
    }
  }
});

test("i18n parity audit across all 7 locales and QML string keys", () => {
  const locales = ["en", "da", "de", "es", "fr", "ja", "pt-BR"];
  const dicts = {};
  for (const loc of locales) {
    const p = path.join(ROOT, "i18n", `${loc}.json`);
    dicts[loc] = JSON.parse(fs.readFileSync(p, "utf8"));
  }
  const enKeys = Object.keys(dicts.en).sort();

  // Check every locale has identical keys and non-empty strings
  for (const loc of locales) {
    const keys = Object.keys(dicts[loc]).sort();
    assert.deepEqual(keys, enKeys, `Locale ${loc} key mismatch vs en.json`);
    for (const k of keys) {
      assert.equal(typeof dicts[loc][k], "string", `${loc}.${k} must be a string`);
      assert.equal(dicts[loc][k].trim().length > 0, true, `${loc}.${k} must be non-empty`);
    }
  }

  // Extract all literal strings.t("...") calls from QML files
  const referenced = new Set();
  for (const file of ["BarWidget.qml", "MoonPanelContent.qml"]) {
    const src = fs.readFileSync(path.join(ROOT, file), "utf8");
    const re = /strings\.t\(\s*"([^"]+)"\s*\)/g;
    let m;
    while ((m = re.exec(src)) !== null) referenced.add(m[1]);
  }
  // Dynamic profile keys
  for (const p of Model.PROFILES) {
    referenced.add(`profile.${p}`);
    referenced.add(`profile.${p}Desc`);
  }

  for (const k of referenced) {
    assert.equal(Object.prototype.hasOwnProperty.call(dicts.en, k), true, `Missing i18n key in en.json: ${k}`);
  }
});
