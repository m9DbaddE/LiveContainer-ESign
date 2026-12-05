import subprocess, plistlib, io, sys, os
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
os.chdir(r'C:\Users\user\Documents\deepseek-harness\default-workspace\lc\LiveContainer')

files = subprocess.run(['git', 'ls-tree', '-r', '--name-only', 'main', 'Resources/'],
                       capture_output=True, text=True, encoding='utf-8').stdout.splitlines()
files = [f for f in files if f.endswith('InfoPlist.strings')]
print('files:', len(files))


def load(ref, path):
    r = subprocess.run(['git', 'show', f'{ref}:{path}'], capture_output=True)
    if r.returncode != 0:
        return None
    return plistlib.loads(r.stdout)


for f in files:
    m = load('main', f)
    l = load('latest', f)
    u = load('upstream/main', f)
    if m is None or l is None:
        print('MISSING', f, 'main' if m is None else 'latest')
        continue
    same_as_up = (l == u)
    keys_m = set(m or {})
    keys_l = set(l or {})
    keys_u = set(u or {}) if u else set()
    only_main = keys_m - keys_l
    if only_main or m != l:
        print(f'{f}')
        print('   main :', dict(sorted((m or {}).items())))
        print('   latest:', dict(sorted((l or {}).items())))
        print('   upstream:', dict(sorted((u or {}).items())) if u else None)
