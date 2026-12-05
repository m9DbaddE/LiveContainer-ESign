# -*- coding: utf-8 -*-
"""Expands Xcode build variables inside the project entitlement templates.

The CI archive runs with CODE_SIGNING_ALLOWED=NO, so Xcode never substitutes
these variables and never embeds the entitlements. Resigning tools (AltStore,
SideStore, 轻松签, zsign) inspect the existing entitlements of every executable
to learn which capabilities the app needs — without them the App Group
(`group.com.SideStore.SideStore` / `group.com.rileytestut.AltStore`) is dropped
and LiveContainer cannot reach its shared container.

Usage: python3 build-support/make-entitlements.py <output-directory>
"""
import io
import os
import plistlib
import re
import sys

TEAM_ID = 'AAAAA11111'
BUNDLE_ID = 'com.kdt.livecontainer'

SUBSTITUTIONS = {
    'DEVELOPMENT_TEAM': TEAM_ID,
    'PRODUCT_BUNDLE_IDENTIFIER': BUNDLE_ID,
    'APP_GROUP_SIDESTORE': 'group.com.SideStore.SideStore',
    'APP_GROUP_ALTSTORE': 'group.com.rileytestut.AltStore',
    'AppIdentifierPrefix': TEAM_ID + '.',
}

SOURCES = [
    ('entitlements.xml', 'LC-app.plist'),
    ('LiveProcess/LiveProcess.entitlements', 'LC-LiveProcess.plist'),
    ('LaunchAppExtension/LaunchAppExtension.entitlements', 'LC-LaunchAppExtension.plist'),
    ('ShareExtension/ShareExtension.entitlements', 'LC-ShareExtension.plist'),
]

VARIABLE = re.compile(r'\$\(([A-Za-z_]+)\)')


def expand(text, origin):
    def replace(match):
        name = match.group(1)
        if name not in SUBSTITUTIONS:
            raise SystemExit('unknown build variable $(%s) in %s' % (name, origin))
        return SUBSTITUTIONS[name]

    expanded = VARIABLE.sub(replace, text)
    if '$(' in expanded:
        raise SystemExit('unexpanded variable left in %s' % origin)
    return expanded


def main():
    out_dir = sys.argv[1] if len(sys.argv) > 1 else 'build/entitlements'
    os.makedirs(out_dir, exist_ok=True)

    for source, target in SOURCES:
        if not os.path.exists(source):
            raise SystemExit('missing entitlement template: %s' % source)
        raw = io.open(source, encoding='utf-8').read()
        expanded = expand(raw, source)

        # Validate that the result is a real plist before handing it to ldid.
        parsed = plistlib.loads(expanded.encode('utf-8'))
        if not isinstance(parsed, dict):
            raise SystemExit('%s did not expand into a plist dict' % source)

        groups = parsed.get('com.apple.security.application-groups') or []
        if groups:
            print('%s -> %s  app groups: %s' % (source, target, ', '.join(groups)))
            expected = {'group.com.SideStore.SideStore', 'group.com.rileytestut.AltStore'}
            missing = expected - set(groups)
            if missing:
                raise SystemExit('%s lost app groups: %s' % (source, ', '.join(sorted(missing))))
        else:
            print('%s -> %s  (no app groups)' % (source, target))

        destination = os.path.join(out_dir, target)
        io.open(destination, 'w', encoding='utf-8', newline='\n').write(expanded)
        print('   wrote %s (%d bytes)' % (destination, len(expanded)))


if __name__ == '__main__':
    main()
