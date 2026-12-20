#!/usr/bin/env python3
"""Generate LaundryHub.xcodeproj (objectVersion 77, folder-synchronized groups).

Files added under App/, Shared/, Widgets/ or UITests/ are picked up by Xcode
automatically, so this only needs re-running when targets or settings change:

    python3 scripts/gen_xcodeproj.py
"""
from __future__ import annotations

import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJ = ROOT / "LaundryHub.xcodeproj"

def oid(name: str) -> str:
    return hashlib.md5(name.encode()).hexdigest()[:24].upper()

APP_PRODUCTS = ["LaundryAPI", "HAClient", "Store", "NFC", "LaundryUI", "FakeHA"]
WIDGET_PRODUCTS = ["LaundryAPI", "HAClient", "Store", "LaundryUI"]
SHARE_PRODUCTS = ["LaundryAPI", "HAClient", "LaundryUI"]
PACKAGE_TESTS = ["LaundryAPITests", "HAClientTests", "StoreTests", "NFCTests", "IntegrationTests"]

objects: list[str] = []

def add(text: str) -> None:
    objects.append(text)

# --- groups ------------------------------------------------------------------
sync_groups = {
    "App": oid("sync.App"), "Shared": oid("sync.Shared"),
    "Widgets": oid("sync.Widgets"), "UITests": oid("sync.UITests"),
    "ShareExtension": oid("sync.ShareExtension"),
}
for name, ident in sync_groups.items():
    add(f"""\t\t{ident} /* {name} */ = {{
\t\t\tisa = PBXFileSystemSynchronizedRootGroup;
\t\t\tpath = {name};
\t\t\tsourceTree = "<group>";
\t\t}};""")

config_files = {
    "Base.xcconfig": "text.xcconfig", "App-Info.plist": "text.plist.xml", "Widgets-Info.plist": "text.plist.xml",
    "LaundryHub.entitlements": "text.plist.entitlements", "Widgets.entitlements": "text.plist.entitlements",
    "PrivacyInfo.xcprivacy": "text.xml", "ShareExtension-Info.plist": "text.plist.xml",
    "ShareExtension.entitlements": "text.plist.entitlements",
}
for name, kind in config_files.items():
    add(f"""\t\t{oid('file.' + name)} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {kind}; path = {name}; sourceTree = "<group>"; }};""")
add(f"""\t\t{oid('group.Config')} /* Config */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{''.join(f'				{oid("file." + n)} /* {n} */,{chr(10)}' for n in config_files)}\t\t\t);
\t\t\tpath = Config;
\t\t\tsourceTree = "<group>";
\t\t}};""")

products = {"LaundryHub.app": ("wrapper.application", oid("product.app")),
            "LaundryHubWidgets.appex": ('"wrapper.app-extension"', oid("product.widgets")),
            "LaundryHubShare.appex": ('"wrapper.app-extension"', oid("product.share")),
            "LaundryHubUITests.xctest": ("wrapper.cfbundle", oid("product.uitests"))}
for name, (kind, ident) in products.items():
    add(f"""\t\t{ident} /* {name} */ = {{isa = PBXFileReference; explicitFileType = {kind}; includeInIndex = 0; path = {name}; sourceTree = BUILT_PRODUCTS_DIR; }};""")
add(f"""\t\t{oid('group.Products')} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{''.join(f'				{v[1]} /* {k} */,{chr(10)}' for k, v in products.items())}\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};""")
add(f"""\t\t{oid('file.package')} /* LaundryKit */ = {{isa = PBXFileReference; lastKnownFileType = wrapper; name = LaundryKit; path = Packages/LaundryKit; sourceTree = "<group>"; }};""")
add(f"""\t\t{oid('group.main')} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{sync_groups['App']} /* App */,
\t\t\t\t{sync_groups['Shared']} /* Shared */,
\t\t\t\t{sync_groups['Widgets']} /* Widgets */,
\t\t\t\t{sync_groups['UITests']} /* UITests */,
\t\t\t\t{sync_groups['ShareExtension']} /* ShareExtension */,
\t\t\t\t{oid('group.Config')} /* Config */,
\t\t\t\t{oid('file.package')} /* LaundryKit */,
\t\t\t\t{oid('group.Products')} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};""")

# --- package -------------------------------------------------------------------
pkg = oid("package.local")
add(f"""\t\t{pkg} /* XCLocalSwiftPackageReference "Packages/LaundryKit" */ = {{
\t\t\tisa = XCLocalSwiftPackageReference;
\t\t\trelativePath = Packages/LaundryKit;
\t\t}};""")

def product_dep(target: str, product: str) -> str:
    ident = oid(f"dep.{target}.{product}")
    add(f"""\t\t{ident} /* {product} */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tpackage = {pkg} /* XCLocalSwiftPackageReference "Packages/LaundryKit" */;
\t\t\tproductName = {product};
\t\t}};""")
    build = oid(f"build.{target}.{product}")
    add(f"""\t\t{build} /* {product} in Frameworks */ = {{isa = PBXBuildFile; productRef = {ident} /* {product} */; }};""")
    return ident

# --- phases ------------------------------------------------------------------
def phase(isa: str, name: str, files: list[str], extra: str = "") -> str:
    ident = oid(f"phase.{name}")
    body = "".join(f"\t\t\t\t{f},\n" for f in files)
    add(f"""\t\t{ident} /* {isa} */ = {{
\t\t\tisa = {isa};
\t\t\tbuildActionMask = 2147483647;
{extra}\t\t\tfiles = (
{body}\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};""")
    return ident

# embed widget extension
embed_file = oid("build.embed.widgets")
add(f"""\t\t{embed_file} /* LaundryHubWidgets.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {products['LaundryHubWidgets.appex'][1]} /* LaundryHubWidgets.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};""")
embed_share = oid("build.embed.share")
add(f"""\t\t{embed_share} /* LaundryHubShare.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {products['LaundryHubShare.appex'][1]} /* LaundryHubShare.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};""")
privacy_build_s = oid("build.privacy.share")
add(f"""\t\t{privacy_build_s} /* PrivacyInfo.xcprivacy in Resources */ = {{isa = PBXBuildFile; fileRef = {oid('file.PrivacyInfo.xcprivacy')} /* PrivacyInfo.xcprivacy */; }};""")
privacy_build = oid("build.privacy")
add(f"""\t\t{privacy_build} /* PrivacyInfo.xcprivacy in Resources */ = {{isa = PBXBuildFile; fileRef = {oid('file.PrivacyInfo.xcprivacy')} /* PrivacyInfo.xcprivacy */; }};""")
# The widget extension reads App Group defaults too, so it carries the same manifest.
privacy_build_w = oid("build.privacy.widgets")
add(f"""\t\t{privacy_build_w} /* PrivacyInfo.xcprivacy in Resources */ = {{isa = PBXBuildFile; fileRef = {oid('file.PrivacyInfo.xcprivacy')} /* PrivacyInfo.xcprivacy */; }};""")

# --- targets -------------------------------------------------------------------
common = {
    "SWIFT_VERSION": "6.0", "IPHONEOS_DEPLOYMENT_TARGET": "18.0", "SDKROOT": "iphoneos",
    "SWIFT_STRICT_CONCURRENCY": "complete", "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "CODE_SIGN_STYLE": "Automatic", "TARGETED_DEVICE_FAMILY": '"1"', "PRODUCT_NAME": '"$(TARGET_NAME)"',
}

def build_configs(name: str, settings: dict[str, str], base: str | None = None) -> str:
    ids = []
    for cfg in ("Debug", "Release"):
        ident = oid(f"cfg.{name}.{cfg}")
        ids.append(ident)
        merged = dict(settings)
        if cfg == "Debug":
            merged.setdefault("SWIFT_ACTIVE_COMPILATION_CONDITIONS", '"DEBUG $(inherited)"')
            merged.setdefault("SWIFT_OPTIMIZATION_LEVEL", '"-Onone"')
            merged.setdefault("ONLY_ACTIVE_ARCH", "YES")
            merged.setdefault("DEBUG_INFORMATION_FORMAT", "dwarf")
            merged.setdefault("ENABLE_TESTABILITY", "YES")
        else:
            merged.setdefault("SWIFT_COMPILATION_MODE", "wholemodule")
            merged.setdefault("DEBUG_INFORMATION_FORMAT", '"dwarf-with-dsym"')
            merged.setdefault("VALIDATE_PRODUCT", "YES")
        body = "".join(f"\t\t\t\t{k} = {v};\n" for k, v in sorted(merged.items()))
        base_ref = f"\t\t\tbaseConfigurationReference = {oid('file.Base.xcconfig')} /* Base.xcconfig */;\n" if base else ""
        add(f"""\t\t{ident} /* {cfg} */ = {{
\t\t\tisa = XCBuildConfiguration;
{base_ref}\t\t\tbuildSettings = {{
{body}\t\t\t}};
\t\t\tname = {cfg};
\t\t}};""")
    list_id = oid(f"cfglist.{name}")
    add(f"""\t\t{list_id} /* Build configuration list for {name} */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{ids[0]} /* Debug */,
\t\t\t\t{ids[1]} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};""")
    return list_id

def target(name: str, product_type: str, product: str, groups: list[str], deps: list[str],
           phases: list[str], settings: dict[str, str], target_deps: list[str] = ()) -> str:
    ident = oid(f"target.{name}")
    cfg = build_configs(name, {**common, **settings}, base="yes")
    add(f"""\t\t{ident} /* {name} */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {cfg} /* Build configuration list for {name} */;
\t\t\tbuildPhases = (
{''.join(f'				{p},{chr(10)}' for p in phases)}\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
{''.join(f'				{d},{chr(10)}' for d in target_deps)}\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
{''.join(f'				{sync_groups[g]} /* {g} */,{chr(10)}' for g in groups)}\t\t\t);
\t\t\tname = {name};
\t\t\tpackageProductDependencies = (
{''.join(f'				{d},{chr(10)}' for d in deps)}\t\t\t);
\t\t\tproductName = {name};
\t\t\tproductReference = {products[product][1]} /* {product} */;
\t\t\tproductType = "{product_type}";
\t\t}};""")
    return ident

# Widgets
w_deps = [product_dep("Widgets", p) for p in WIDGET_PRODUCTS]
w_target = target(
    "LaundryHubWidgets", "com.apple.product-type.app-extension", "LaundryHubWidgets.appex", ["Widgets", "Shared"], w_deps,
    [phase("PBXSourcesBuildPhase", "w.sources", []),
     phase("PBXFrameworksBuildPhase", "w.frameworks", [oid(f"build.Widgets.{p}") for p in WIDGET_PRODUCTS]),
     phase("PBXResourcesBuildPhase", "w.resources", [privacy_build_w])],
    {"PRODUCT_BUNDLE_IDENTIFIER": '"$(LH_BUNDLE_ID).widgets"', "INFOPLIST_FILE": "Config/Widgets-Info.plist",
     "GENERATE_INFOPLIST_FILE": "YES", "INFOPLIST_KEY_CFBundleDisplayName": '"Laundry Hub"',
     "CODE_SIGN_ENTITLEMENTS": "Config/Widgets.entitlements", "SKIP_INSTALL": "YES",
     "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"',
     "APPLICATION_EXTENSION_API_ONLY": "YES"},
)

# container item proxy + target dependency (app embeds widgets)
proxy = oid("proxy.widgets")
add(f"""\t\t{proxy} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {oid('project')} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {w_target};
\t\t\tremoteInfo = LaundryHubWidgets;
\t\t}};""")
tdep = oid("tdep.widgets")
add(f"""\t\t{tdep} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {w_target} /* LaundryHubWidgets */;
\t\t\ttargetProxy = {proxy} /* PBXContainerItemProxy */;
\t\t}};""")

# Share extension ("Add to Laundry Hub", v0.3.4 smart add)
s_deps = [product_dep("Share", p) for p in SHARE_PRODUCTS]
s_target = target(
    "LaundryHubShare", "com.apple.product-type.app-extension", "LaundryHubShare.appex", ["ShareExtension", "Shared"], s_deps,
    [phase("PBXSourcesBuildPhase", "s.sources", []),
     phase("PBXFrameworksBuildPhase", "s.frameworks", [oid(f"build.Share.{p}") for p in SHARE_PRODUCTS]),
     phase("PBXResourcesBuildPhase", "s.resources", [privacy_build_s])],
    {"PRODUCT_BUNDLE_IDENTIFIER": '"$(LH_BUNDLE_ID).share"', "INFOPLIST_FILE": "Config/ShareExtension-Info.plist",
     "GENERATE_INFOPLIST_FILE": "YES", "INFOPLIST_KEY_CFBundleDisplayName": '"Add to Laundry Hub"',
     "CODE_SIGN_ENTITLEMENTS": "Config/ShareExtension.entitlements", "SKIP_INSTALL": "YES",
     "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"',
     "APPLICATION_EXTENSION_API_ONLY": "YES"},
)
proxy_s = oid("proxy.share")
add(f"""\t\t{proxy_s} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {oid('project')} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {s_target};
\t\t\tremoteInfo = LaundryHubShare;
\t\t}};""")
tdep_s = oid("tdep.share")
add(f"""\t\t{tdep_s} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {s_target} /* LaundryHubShare */;
\t\t\ttargetProxy = {proxy_s} /* PBXContainerItemProxy */;
\t\t}};""")

# The app's colours, type, spacing, radii and icons come from design/tokens.json
# (the server's spec): the build fails if Tokens.generated.swift has drifted.
tokens_phase = oid("phase.a.tokens")
add(f"""\t\t{tokens_phase} /* Check design tokens */ = {{
\t\t\tisa = PBXShellScriptBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\tinputFileListPaths = (
\t\t\t);
\t\t\tinputPaths = (
\t\t\t\t"$(SRCROOT)/design/tokens.json",
\t\t\t\t"$(SRCROOT)/design/UPSTREAM",
\t\t\t\t"$(SRCROOT)/scripts/gen_tokens.py",
\t\t\t\t"$(SRCROOT)/Packages/LaundryKit/Sources/LaundryUI/Tokens.generated.swift",
\t\t\t);
\t\t\tname = "Check design tokens";
\t\t\toutputFileListPaths = (
\t\t\t);
\t\t\toutputPaths = (
\t\t\t\t"$(DERIVED_FILE_DIR)/design-tokens.stamp",
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t\tshellPath = /bin/sh;
\t\t\tshellScript = "/usr/bin/python3 \\"$SRCROOT/scripts/gen_tokens.py\\" --check --stamp \\"$DERIVED_FILE_DIR/design-tokens.stamp\\"\n";
\t\t}};""")

a_deps = [product_dep("App", p) for p in APP_PRODUCTS]
embed_phase = phase("PBXCopyFilesBuildPhase", "a.embed", [embed_file, embed_share],
                    '\t\t\tdstPath = "";\n\t\t\tdstSubfolderSpec = 13;\n\t\t\tname = "Embed Foundation Extensions";\n')
app_target = target(
    "LaundryHub", "com.apple.product-type.application", "LaundryHub.app", ["App", "Shared"], a_deps,
    [tokens_phase,
     phase("PBXSourcesBuildPhase", "a.sources", []),
     phase("PBXFrameworksBuildPhase", "a.frameworks", [oid(f"build.App.{p}") for p in APP_PRODUCTS]),
     phase("PBXResourcesBuildPhase", "a.resources", [privacy_build]),
     embed_phase],
    {"PRODUCT_BUNDLE_IDENTIFIER": '"$(LH_BUNDLE_ID)"', "INFOPLIST_FILE": "Config/App-Info.plist",
     "GENERATE_INFOPLIST_FILE": "YES", "CODE_SIGN_ENTITLEMENTS": "Config/LaundryHub.entitlements",
     "INFOPLIST_KEY_CFBundleDisplayName": '"Laundry Hub"',
     "INFOPLIST_KEY_LSApplicationCategoryType": '"public.app-category.lifestyle"',
     # Plain words, matching PRIVACY.md in thermitehash/ha-laundry-hub ("iPhone permissions").
     "INFOPLIST_KEY_NFCReaderUsageDescription": '"To read a garment\'s tag when you hold it to your iPhone. Laundry Hub never writes to tags."',
     "INFOPLIST_KEY_NSCameraUsageDescription": '"To take photos of your garments and their labels, and to name the color of a garment when you match it with the camera. Photos go only to your own Home Assistant; color matching stays on your iPhone."',
     "INFOPLIST_KEY_NSLocalNetworkUsageDescription": '"To find your Home Assistant server on your home network."',
     # The photo picker runs outside the app and hands over only what you pick, so iOS never asks
     # for photo library access; this string is here for any future direct library read.
     "INFOPLIST_KEY_NSPhotoLibraryUsageDescription": '"To pick garment photos and product-page screenshots. Only the photos you choose are used, and they go only to your own Home Assistant."',
     "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
     "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone": '"UIInterfaceOrientationPortrait"',
     "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES",
     "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
     "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks"', "ENABLE_PREVIEWS": "YES"},
    target_deps=[tdep, tdep_s],
)

proxy2 = oid("proxy.app")
add(f"""\t\t{proxy2} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {oid('project')} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {app_target};
\t\t\tremoteInfo = LaundryHub;
\t\t}};""")
tdep2 = oid("tdep.app")
add(f"""\t\t{tdep2} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {app_target} /* LaundryHub */;
\t\t\ttargetProxy = {proxy2} /* PBXContainerItemProxy */;
\t\t}};""")
ui_target = target(
    "LaundryHubUITests", "com.apple.product-type.bundle.ui-testing", "LaundryHubUITests.xctest", ["UITests"], [],
    [phase("PBXSourcesBuildPhase", "u.sources", []), phase("PBXFrameworksBuildPhase", "u.frameworks", []),
     phase("PBXResourcesBuildPhase", "u.resources", [])],
    {"PRODUCT_BUNDLE_IDENTIFIER": '"$(LH_BUNDLE_ID).uitests"', "GENERATE_INFOPLIST_FILE": "YES",
     "TEST_TARGET_NAME": "LaundryHub"},
    target_deps=[tdep2],
)

project_cfg = build_configs("project", {"CLANG_ENABLE_MODULES": "YES", "SWIFT_EMIT_LOC_STRINGS": "YES",
                                        "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES"})
add(f"""\t\t{oid('project')} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 2700;
\t\t\t\tLastUpgradeCheck = 2700;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{ui_target} = {{TestTargetID = {app_target}; }};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {project_cfg} /* Build configuration list for PBXProject */;
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {oid('group.main')};
\t\t\tminimizedProjectReferenceProxies = 1;
\t\t\tpackageReferences = (
\t\t\t\t{pkg} /* XCLocalSwiftPackageReference "Packages/LaundryKit" */,
\t\t\t);
\t\t\tpreferredProjectObjectVersion = 77;
\t\t\tproductRefGroup = {oid('group.Products')} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{app_target} /* LaundryHub */,
\t\t\t\t{w_target} /* LaundryHubWidgets */,
\t\t\t\t{s_target} /* LaundryHubShare */,
\t\t\t\t{ui_target} /* LaundryHubUITests */,
\t\t\t);
\t\t}};""")

PROJ.mkdir(exist_ok=True)
(PROJ / "project.pbxproj").write_text(
    "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 77;\n\tobjects = {\n\n"
    + "\n".join(objects) + f"\n\t}};\n\trootObject = {oid('project')} /* Project object */;\n}}\n"
)

# --- shared scheme: app + widgets, UI tests and every package test target -------
def ref(ident: str, name: str, product: str, container: str = "container:LaundryHub.xcodeproj") -> str:
    return (f'<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{ident}" '
            f'BuildableName = "{product}" BlueprintName = "{name}" ReferencedContainer = "{container}"></BuildableReference>')

pkg_tests = "".join(
    f'<TestableReference skipped = "NO">{ref(t, t, t, "container:Packages/LaundryKit")}</TestableReference>\n'
    for t in PACKAGE_TESTS)
scheme_dir = PROJ / "xcshareddata" / "xcschemes"
scheme_dir.mkdir(parents=True, exist_ok=True)
app_ref = ref(app_target, "LaundryHub", "LaundryHub.app")
(scheme_dir / "LaundryHub.xcscheme").write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "2700" version = "1.7">
<BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
<BuildActionEntries>
<BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
{app_ref}
</BuildActionEntry>
</BuildActionEntries>
</BuildAction>
<TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
<Testables>
{pkg_tests}<TestableReference skipped = "NO">{ref(ui_target, "LaundryHubUITests", "LaundryHubUITests.xctest")}</TestableReference>
</Testables>
</TestAction>
<LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
<BuildableProductRunnable runnableDebuggingMode = "0">
{app_ref}
</BuildableProductRunnable>
</LaunchAction>
<ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
<BuildableProductRunnable runnableDebuggingMode = "0">
{app_ref}
</BuildableProductRunnable>
</ProfileAction>
<AnalyzeAction buildConfiguration = "Debug"></AnalyzeAction>
<ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"></ArchiveAction>
</Scheme>
""")
print("wrote", PROJ)
