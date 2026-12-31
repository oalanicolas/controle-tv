#!/usr/bin/env python3
"""Fail when project.yml and ControleTV.xcodeproj disagree.

Xcode edits and version bumps kept landing only in project.pbxproj.
scripts/build-verify.sh regenerates the Xcode project from project.yml when
xcodegen is installed, so a stale spec rewinds the version, drops the widget
target, and points Info.plist at a path that no longer exists.

Update both files, then re-run: python3 scripts/check-project-sync.py
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

try:
    import yaml
except ImportError as exc:  # pragma: no cover
    raise SystemExit("PyYAML is required: python3 -m pip install pyyaml") from exc


SETTING_KEYS = (
    "MARKETING_VERSION",
    "CURRENT_PROJECT_VERSION",
    "PRODUCT_BUNDLE_IDENTIFIER",
    "INFOPLIST_FILE",
    "CODE_SIGN_ENTITLEMENTS",
)


def fail(errors: list[str], message: str) -> None:
    errors.append(message)


def load_yml(path: Path) -> dict:
    with path.open() as handle:
        data = yaml.safe_load(handle)
    if not isinstance(data, dict):
        raise SystemExit(f"{path} is not a mapping")
    return data


def yml_settings(spec: dict, target: str | None = None) -> dict[str, str]:
    values: dict[str, str] = {}
    base = ((spec.get("settings") or {}).get("base") or {})
    for key in SETTING_KEYS:
        if key in base:
            values[key] = str(base[key])
    if target:
        target_base = (
            ((spec.get("targets") or {}).get(target) or {}).get("settings") or {}
        ).get("base") or {}
        for key in SETTING_KEYS:
            if key in target_base:
                values[key] = str(target_base[key])
    return values


def yml_widget_app_sources(spec: dict) -> set[str]:
    sources = ((spec.get("targets") or {}).get("ControleTVWidget") or {}).get("sources") or []
    paths: set[str] = set()
    for item in sources:
        path = item.get("path") if isinstance(item, dict) else item
        if isinstance(path, str) and path.startswith("ControleTV/") and path.endswith(".swift"):
            paths.add(path)
    return paths


def pbx_target_settings(pbx: str) -> dict[str, dict[str, str]]:
    """Read Debug/Release build settings for each native target."""
    configs: dict[str, dict[str, str]] = {}
    for match in re.finditer(
        r"isa = XCBuildConfiguration;\s*buildSettings = \{(?P<body>.*?)\n\t\t\t\};\n\t\t\tname = (?P<name>\w+);",
        pbx,
        re.S,
    ):
        body = match.group("body")
        settings: dict[str, str] = {}
        for key in SETTING_KEYS:
            found = re.search(rf"(?:^|\n)\s*{key} = ([^;]+);", body)
            if found:
                settings[key] = found.group(1).strip().strip('"')
        if "PRODUCT_BUNDLE_IDENTIFIER" in settings:
            configs[settings["PRODUCT_BUNDLE_IDENTIFIER"] + ":" + match.group("name")] = settings

    by_bundle: dict[str, dict[str, str]] = {}
    for settings in configs.values():
        bundle = settings["PRODUCT_BUNDLE_IDENTIFIER"]
        previous = by_bundle.get(bundle)
        if previous and previous != settings:
            # Keep going; Debug/Release mismatches are reported by the caller.
            by_bundle[bundle] = settings
        else:
            by_bundle[bundle] = settings
    return by_bundle


def pbx_debug_release_mismatch(pbx: str) -> list[str]:
    grouped: dict[str, list[dict[str, str]]] = {}
    for match in re.finditer(
        r"isa = XCBuildConfiguration;\s*buildSettings = \{(?P<body>.*?)\n\t\t\t\};\n\t\t\tname = (?P<name>\w+);",
        pbx,
        re.S,
    ):
        body = match.group("body")
        settings: dict[str, str] = {}
        for key in SETTING_KEYS:
            found = re.search(rf"(?:^|\n)\s*{key} = ([^;]+);", body)
            if found:
                settings[key] = found.group(1).strip().strip('"')
        bundle = settings.get("PRODUCT_BUNDLE_IDENTIFIER")
        if bundle:
            grouped.setdefault(bundle, []).append(settings)
    errors: list[str] = []
    for bundle, items in grouped.items():
        first = items[0]
        for other in items[1:]:
            if other != first:
                errors.append(
                    f"{bundle}: Debug and Release disagree in project.pbxproj "
                    f"({first} vs {other}). Keep both configurations in sync."
                )
    return errors


def pbx_widget_app_sources(pbx: str) -> set[str]:
    widget_sources = re.search(
        r"CC0000000000000000000047 /\* Sources \*/ = \{.*?files = \((.*?)\);",
        pbx,
        re.S,
    )
    if not widget_sources:
        # Fall back to any ControleTV/*.swift compiled as an explicit PBXBuildFile.
        return set(re.findall(r"/\* (ControleTV/[^ ]+\.swift) in Sources \*/", pbx))
    return set(re.findall(r"/\* (ControleTV/[^ ]+\.swift) in Sources \*/", widget_sources.group(1)))


def pbx_has_target(pbx: str, name: str) -> bool:
    return bool(re.search(rf'isa = PBXNativeTarget;\s*.*?name = {re.escape(name)};', pbx, re.S))


def check(root: Path) -> list[str]:
    errors: list[str] = []
    yml_path = root / "project.yml"
    pbx_path = root / "ControleTV.xcodeproj" / "project.pbxproj"
    if not yml_path.is_file():
        return [f"missing {yml_path}"]
    if not pbx_path.is_file():
        return [f"missing {pbx_path}"]

    spec = load_yml(yml_path)
    pbx = pbx_path.read_text()
    yml_targets = set((spec.get("targets") or {}).keys())
    errors.extend(pbx_debug_release_mismatch(pbx))

    for target in sorted(yml_targets):
        if not pbx_has_target(pbx, target):
            fail(
                errors,
                f"project.yml defines target {target}, but ControleTV.xcodeproj does not. "
                "Add the target to the Xcode project or regenerate it from project.yml.",
            )

    pbx_targets = set(re.findall(r"isa = PBXNativeTarget;\s*.*?name = ([^;]+);", pbx, re.S))
    for target in sorted(pbx_targets - yml_targets):
        fail(
            errors,
            f"ControleTV.xcodeproj has target {target}, but project.yml does not. "
            "Add it to project.yml so xcodegen cannot drop it.",
        )

    pbx_by_bundle = pbx_target_settings(pbx)
    bundle_for_target = {
        "ControleTV": "com.alanicolas.controletv",
        "ControleTVWidget": "com.alanicolas.controletv.widget",
        "ControleTVTests": "com.alanicolas.controletv.tests",
    }

    yml_base = yml_settings(spec)
    for target, bundle in bundle_for_target.items():
        if target not in yml_targets:
            continue
        yml = yml_settings(spec, target)
        pbx_settings = pbx_by_bundle.get(bundle)
        if pbx_settings is None:
            fail(errors, f"project.pbxproj has no build settings for {bundle}.")
            continue
        for key in ("MARKETING_VERSION", "CURRENT_PROJECT_VERSION"):
            expected = yml.get(key) or yml_base.get(key)
            actual = pbx_settings.get(key)
            if expected and actual and str(expected) != str(actual):
                fail(
                    errors,
                    f"{target} {key} is {actual} in project.pbxproj and {expected} in project.yml. "
                    "Bump the version in both files.",
                )
        for key in ("PRODUCT_BUNDLE_IDENTIFIER", "INFOPLIST_FILE", "CODE_SIGN_ENTITLEMENTS"):
            expected = yml.get(key)
            actual = pbx_settings.get(key)
            if expected and actual and expected != actual:
                fail(
                    errors,
                    f"{target} {key} is {actual} in project.pbxproj and {expected} in project.yml. "
                    "Keep the Xcode project and project.yml aligned.",
                )
            path_value = actual or expected
            if key in ("INFOPLIST_FILE", "CODE_SIGN_ENTITLEMENTS") and path_value:
                if not (root / path_value).is_file():
                    fail(
                        errors,
                        f"{target} {key} points at {path_value}, which is not in the repo. "
                        "Update project.yml and project.pbxproj to the real path.",
                    )

    if "ControleTVWidget" in yml_targets or "ControleTVWidget" in pbx_targets:
        yml_sources = yml_widget_app_sources(spec)
        pbx_sources = pbx_widget_app_sources(pbx)
        missing_in_yml = sorted(pbx_sources - yml_sources)
        missing_in_pbx = sorted(yml_sources - pbx_sources)
        if missing_in_yml:
            fail(
                errors,
                "Widget target compiles app files missing from project.yml: "
                + ", ".join(missing_in_yml)
                + ". Add them under ControleTVWidget.sources.",
            )
        if missing_in_pbx:
            fail(
                errors,
                "project.yml lists widget app files missing from project.pbxproj: "
                + ", ".join(missing_in_pbx)
                + ". Add them to the widget Sources build phase.",
            )

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    args = parser.parse_args()
    errors = check(args.root.resolve())
    if errors:
        print("project.yml and ControleTV.xcodeproj are out of sync:", file=sys.stderr)
        for error in errors:
            print(f"- {error}", file=sys.stderr)
        return 1
    print("project.yml matches ControleTV.xcodeproj")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
