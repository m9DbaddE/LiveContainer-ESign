import plistlib, glob, os, sys

base = glob.glob('ipa_x/Payload/*.app')[0]
print('APP dir:', base)
d = plistlib.load(open(os.path.join(base, 'Info.plist'), 'rb'))
for k in ('CFBundleDisplayName', 'CFBundleName', 'CFBundleIdentifier',
          'CFBundleShortVersionString', 'CFBundleVersion', 'MinimumOSVersion'):
    print(f'{k} = {d.get(k)!r}')
print('--- Frameworks ---')
fw = os.path.join(base, 'Frameworks')
for f in sorted(os.listdir(fw)):
    p = os.path.join(fw, f)
    print(' ', f, os.path.getsize(p) if os.path.isfile(p) else '<dir>')
print('--- AppIcon / png at top level ---')
for f in sorted(os.listdir(base)):
    if 'AppIcon' in f or f.lower().endswith('.png'):
        print(' ', f, os.path.getsize(os.path.join(base, f)))
print('--- Assets.car ---')
car = os.path.join(base, 'Assets.car')
print(' Assets.car', os.path.getsize(car) if os.path.exists(car) else 'MISSING')
