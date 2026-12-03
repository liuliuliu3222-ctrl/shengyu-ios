#!/usr/bin/env python3
"""生成 ShengYu.xcodeproj/project.pbxproj（传统 objectVersion 56，无需 XcodeGen）。"""

import hashlib
import os
import sys

ROOT = os.environ.get("GITHUB_WORKSPACE", os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, "ShengYu")
PROJECT = os.path.join(ROOT, "ShengYu.xcodeproj")

BUNDLE_ID = "com.shengyu.voice.ios"
TARGET = "ShengYu"


def fid(seed: str) -> str:
    return hashlib.md5(seed.encode("utf-8")).hexdigest()[:24].upper()


def _solid_png(size: int, rgba) -> bytes:
    """用纯标准库生成一张纯色 PNG（不依赖 PIL，云端/本地均可运行）。"""
    import struct
    import zlib

    def chunk(tag: bytes, data: bytes) -> bytes:
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    row = bytes([0]) + bytes(rgba) * size
    raw = row * size
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b"")
    )


def ensure_app_icon(src: str):
    """确保 Assets.xcassets/AppIcon.appiconset 存在且含图标，避免 actool 真机编译失败。"""
    import json

    catalog = os.path.join(src, "Assets.xcassets")
    iconset = os.path.join(catalog, "AppIcon.appiconset")
    os.makedirs(iconset, exist_ok=True)

    catalog_json = os.path.join(catalog, "Contents.json")
    if not os.path.exists(catalog_json):
        with open(catalog_json, "w", encoding="utf-8") as f:
            json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)

    set_json = os.path.join(iconset, "Contents.json")
    if not os.path.exists(set_json):
        with open(set_json, "w", encoding="utf-8") as f:
            json.dump(
                {
                    "images": [
                        {
                            "filename": "AppIcon-1024.png",
                            "idiom": "universal",
                            "platform": "ios",
                            "size": "1024x1024",
                        }
                    ],
                    "info": {"author": "xcode", "version": 1},
                },
                f,
                indent=2,
            )

    icon = os.path.join(iconset, "AppIcon-1024.png")
    if not os.path.exists(icon):
        # 兜底占位图：深蓝底。仓库里已有的精致"声"字图标不受影响。
        with open(icon, "wb") as f:
            f.write(_solid_png(1024, (30, 40, 110, 255)))
        print("generated placeholder AppIcon")


def main() -> int:
    swift_files = sorted(f for f in os.listdir(SRC) if f.endswith(".swift"))
    if not swift_files:
        print("no swift files", file=sys.stderr)
        return 1
    # Objective-C 异常捕获层：AVAudioEngine 抛 NSException 时用 @try/@catch 兜住，
    # 避免ative 音频操作导致启动/收流时闪退。
    objc_files = sorted(f for f in os.listdir(SRC) if f.endswith(".m"))
    has_bridge = os.path.exists(os.path.join(SRC, "ShengYu-Bridging-Header.h"))

    os.makedirs(PROJECT, exist_ok=True)

    # 工程引用了 AppIcon，真机编译 actool 必须有该资源集，否则报
    # "None of the input catalogs contained a matching ... app icon set named AppIcon"。
    # 若缺失则生成一个占位图标（1024x1024 深蓝底 + 白圆），保证从零 clone 也能 build。
    ensure_app_icon(SRC)

    product_ref = fid("product")
    info_ref = fid("info")
    main_group = fid("group-main")
    src_group = fid("group-src")
    products_group = fid("group-products")
    framework_phase = fid("phase-frameworks")
    sources_phase = fid("phase-sources")
    resources_phase = fid("phase-resources")
    native_target = fid("target")
    project_obj = fid("project")
    cfg_list_project = fid("cfglist-project")
    cfg_list_target = fid("cfglist-target")
    cfg_proj_debug = fid("cfg-proj-debug")
    cfg_proj_release = fid("cfg-proj-release")
    cfg_tgt_debug = fid("cfg-tgt-debug")
    cfg_tgt_release = fid("cfg-tgt-release")

    build_files = []
    file_refs = []
    group_children = []

    for name in swift_files:
        ref = fid("fileref:" + name)
        build = fid("buildfile:" + name)
        file_refs.append(
            f'\t\t{ref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {name}; sourceTree = "<group>"; }};\n'
        )
        build_files.append(
            f'\t\t{build} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {ref} /* {name} */; }};\n'
        )
        group_children.append(f'\t\t\t\t{ref} /* {name} */,\n')

    sources_entries = "".join(
        f'\t\t\t\t{fid("buildfile:" + name)} /* {name} in Sources */,\n' for name in swift_files
    )

    # 把 .m 文件加进 PBXFileReference / PBXBuildFile / group / Sources
    for name in objc_files:
        ref = fid("fileref:" + name)
        build = fid("buildfile:" + name)
        file_refs.append(
            f'\t\t{ref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.c.objc; path = {name}; sourceTree = "<group>"; }};\n'
        )
        build_files.append(
            f'\t\t{build} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {ref} /* {name} */; }};\n'
        )
        group_children.append(f'\t\t\t\t{ref} /* {name} */,\n')
        sources_entries += f'\t\t\t\t{build} /* {name} in Sources */,\n'
    # 桥接头加入 group（仅引用，不参与编译）
    if has_bridge:
        bridge_ref = fid("fileref:bridge")
        file_refs.append(
            f'\t\t{bridge_ref} /* ShengYu-Bridging-Header.h */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.c.h; path = ShengYu-Bridging-Header.h; sourceTree = "<group>"; }};\n'
        )
        group_children.append(f'\t\t\t\t{bridge_ref} /* ShengYu-Bridging-Header.h */,\n')

    file_refs.append(
        f'\t\t{info_ref} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>"; }};\n'
    )
    assets_ref = fid("assets")
    file_refs.append(
        f'\t\t{assets_ref} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>"; }};\n'
    )
    resources_build_file = fid("buildfile:assets")
    build_files.append(
        f'\t\t{resources_build_file} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {assets_ref} /* Assets.xcassets */; }};\n'
    )
    file_refs.append(
        f'\t\t{product_ref} /* {TARGET}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {TARGET}.app; sourceTree = BUILT_PRODUCTS_DIR; }};\n'
    )
    group_children.append(f'\t\t\t\t{info_ref} /* Info.plist */,\n')
    group_children.append(f'\t\t\t\t{assets_ref} /* Assets.xcassets */,\n')

    project_settings_base = """\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ANALYZER_NONNULL = YES;
\t\t\t\tCLANG_ANALYZER_NUMBER_OBJECT_CONVERSION = YES_AGGRESSIVE;
\t\t\t\tCLANG_CXX_LANGUAGE_STANDARD = "gnu++20";
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCLANG_ENABLE_OBJC_WEAK = YES;
\t\t\t\tCLANG_WARN_BLOCK_CAPTURE_AUTORELEASING = YES;
\t\t\t\tCLANG_WARN_BOOL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_COMMA = YES;
\t\t\t\tCLANG_WARN_CONSTANT_CONVERSION = YES;
\t\t\t\tCLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS = YES;
\t\t\t\tCLANG_WARN_DIRECT_OBJC_ISA_USAGE = YES_ERROR;
\t\t\t\tCLANG_WARN_DOCUMENTATION_COMMENTS = YES;
\t\t\t\tCLANG_WARN_EMPTY_BODY = YES;
\t\t\t\tCLANG_WARN_ENUM_CONVERSION = YES;
\t\t\t\tCLANG_WARN_INFINITE_RECURSION = YES;
\t\t\t\tCLANG_WARN_INT_CONVERSION = YES;
\t\t\t\tCLANG_WARN_NON_LITERAL_NULL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_OBJC_LITERAL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_OBJC_ROOT_CLASS = YES_ERROR;
\t\t\t\tCLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER = YES;
\t\t\t\tCLANG_WARN_RANGE_LOOP_ANALYSIS = YES;
\t\t\t\tCLANG_WARN_STRICT_PROTOTYPES = YES;
\t\t\t\tCLANG_WARN_SUSPICIOUS_MOVE = YES;
\t\t\t\tCLANG_WARN_UNGUARDED_AVAILABILITY = YES_AGGRESSIVE;
\t\t\t\tCLANG_WARN_UNREACHABLE_CODE = YES;
\t\t\t\tCLANG_WARN__DUPLICATE_METHOD_MATCH = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;
\t\t\t\tENABLE_USER_SCRIPT_SANDBOXING = NO;
\t\t\t\tGCC_C_LANGUAGE_STANDARD = gnu17;
\t\t\t\tGCC_NO_COMMON_BLOCKS = YES;
\t\t\t\tGCC_WARN_64_TO_32_BIT_CONVERSION = YES;
\t\t\t\tGCC_WARN_ABOUT_RETURN_TYPE = YES_ERROR;
\t\t\t\tGCC_WARN_UNDECLARED_SELECTOR = YES;
\t\t\t\tGCC_WARN_UNINITIALIZED_AUTOS = YES_AGGRESSIVE;
\t\t\t\tGCC_WARN_UNUSED_FUNCTION = YES;
\t\t\t\tGCC_WARN_UNUSED_VARIABLE = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 26.0;
\t\t\t\tLOCALIZATION_PREFERS_STRING_CATALOGS = YES;
\t\t\t\tMTL_FAST_MATH = YES;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_STRICT_CONCURRENCY = minimal;
"""

    proj_debug_extra = """\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;
\t\t\t\tENABLE_TESTABILITY = YES;
\t\t\t\tGCC_DYNAMIC_NO_PIC = NO;
\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;
\t\t\t\tGCC_PREPROCESSOR_DEFINITIONS = (
\t\t\t\t\t"DEBUG=1",
\t\t\t\t\t"$(inherited)",
\t\t\t\t);
\t\t\t\tMTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
\t\t\t\tONLY_ACTIVE_ARCH = YES;
\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
"""

    proj_release_extra = """\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
\t\t\t\tENABLE_NS_ASSERTIONS = NO;
\t\t\t\tMTL_ENABLE_DEBUG_INFO = NO;
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tVALIDATE_PRODUCT = YES;
"""

    bridge_setting = (
        f'\t\t\t\tSWIFT_OBJC_BRIDGING_HEADER = {TARGET}/ShengYu-Bridging-Header.h;\n'
        if has_bridge else ""
    )
    target_settings = f"""\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
{bridge_setting}
\t\t\t\tCURRENT_PROJECT_VERSION = 61;
\t\t\t\tENABLE_PREVIEWS = YES;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = {TARGET}/Info.plist;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 26.0;
\t\t\t\tMARKETING_VERSION = 3.7.7;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID};
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;
\t\t\t\tSWIFT_STRICT_CONCURRENCY = minimal;
\t\t\t\tSWIFT_VERSION = 5.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
"""

    content = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{''.join(build_files)}/* End PBXBuildFile section */

/* Begin PBXFileReference section */
{''.join(file_refs)}/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{framework_phase} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{main_group} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{src_group} /* {TARGET} */,
\t\t\t\t{products_group} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{src_group} /* {TARGET} */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{''.join(group_children)}\t\t\t);
\t\t\tpath = {TARGET};
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{products_group} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{product_ref} /* {TARGET}.app */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{native_target} /* {TARGET} */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {cfg_list_target} /* Build configuration list for PBXNativeTarget "{TARGET}" */;
\t\t\tbuildPhases = (
\t\t\t\t{sources_phase} /* Sources */,
\t\t\t\t{framework_phase} /* Frameworks */,
\t\t\t\t{resources_phase} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = {TARGET};
\t\t\tproductName = {TARGET};
\t\t\tproductReference = {product_ref} /* {TARGET}.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{project_obj} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1500;
\t\t\t\tLastUpgradeCheck = 1500;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{native_target} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;
\t\t\t\t\t}};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {cfg_list_project} /* Build configuration list for PBXProject "{TARGET}" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t\t"zh-Hans",
\t\t\t);
\t\t\tmainGroup = {main_group};
\t\t\tproductRefGroup = {products_group} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{native_target} /* {TARGET} */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{resources_phase} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{resources_build_file} /* Assets.xcassets in Resources */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{sources_phase} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{sources_entries}\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
\t\t{cfg_proj_debug} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{project_settings_base}{proj_debug_extra}\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{cfg_proj_release} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{project_settings_base}{proj_release_extra}\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{cfg_tgt_debug} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{target_settings}\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{cfg_tgt_release} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{target_settings}\t\t\t}};
\t\t\tname = Release;
\t\t}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t{cfg_list_project} /* Build configuration list for PBXProject "{TARGET}" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{cfg_proj_debug} /* Debug */,
\t\t\t\t{cfg_proj_release} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{cfg_list_target} /* Build configuration list for PBXNativeTarget "{TARGET}" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{cfg_tgt_debug} /* Debug */,
\t\t\t\t{cfg_tgt_release} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
/* End XCConfigurationList section */
\t}};
\trootObject = {project_obj} /* Project object */;
}}
"""

    path = os.path.join(PROJECT, "project.pbxproj")
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(content)

    print(f"wrote {path}")
    print(f"swift files: {len(swift_files)}")
    for name in swift_files:
        print("  -", name)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
