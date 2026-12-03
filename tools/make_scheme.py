#!/usr/bin/env python3
"""从 project.pbxproj 解析出 ShengYu target，生成共享 scheme。
xcodebuild -scheme ShengYu 需要它；gen_project.py 不产出，故单独生成。
"""
import re
import pathlib

root = pathlib.Path(__file__).resolve().parent.parent
proj = root / "ShengYu.xcodeproj" / "project.pbxproj"
text = proj.read_text(encoding="utf-8")

# PBXNativeTarget 形如:  A1B2C3... /* ShengYu */ = { isa = PBXNativeTarget; ...
m = re.search(r"([0-9A-Fa-f]{24})\s*/\*\s*ShengYu\s*\*/\s*=\s*\{\s*isa\s*=\s*PBXNativeTarget\s*;", text)
if not m:
    raise SystemExit("错误：在 project.pbxproj 中找不到 ShengYu 的 PBXNativeTarget UUID")
uuid = m.group(1)

scheme_dir = root / "ShengYu.xcodeproj" / "xcshareddata" / "xcschemes"
scheme_dir.mkdir(parents=True, exist_ok=True)
scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.7">
   <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference
               BuildableIdentifier="primary"
               BlueprintIdentifier="{uuid}"
               BuildableName="ShengYu.app"
               BlueprintName="ShengYu"
               ReferencedContainer="container:ShengYu.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference
            BuildableIdentifier="primary"
            BlueprintIdentifier="{uuid}"
            BuildableName="ShengYu.app"
            BlueprintName="ShengYu"
            ReferencedContainer="container:ShengYu.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference
            BuildableIdentifier="primary"
            BlueprintIdentifier="{uuid}"
            BuildableName="ShengYu.app"
            BlueprintName="ShengYu"
            ReferencedContainer="container:ShengYu.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration="Debug">
   </AnalyzeAction>
   <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES">
   </ArchiveAction>
</Scheme>
'''
out = scheme_dir / "ShengYu.xcscheme"
out.write_text(scheme, encoding="utf-8")
print(f"已生成 scheme: {out} (target {uuid})")
