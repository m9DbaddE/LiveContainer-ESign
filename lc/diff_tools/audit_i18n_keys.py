import json, subprocess, os, sys, io
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
os.chdir(r'C:\Users\user\Documents\deepseek-harness\default-workspace\lc\LiveContainer')


def cat(ref):
    return subprocess.run(['git', 'show', f'{ref}:Resources/Localizable.xcstrings'],
                          capture_output=True, text=True, encoding='utf-8').stdout


main = json.loads(cat('main'))
latest = json.loads(cat('latest'))
mk, lk = set(main['strings']), set(latest['strings'])
print('main keys  :', len(mk))
print('latest keys:', len(lk))
missing = sorted(mk - lk)
print('missing in latest:', len(missing))
for k in missing[:40]:
    print('   -', k)

# 也检查 41ed78a 基线的 key 是否都在
base = json.loads(cat('41ed78a'))
bk = set(base['strings'])
print('\nbase keys:', len(bk), '| base missing in latest:', len(bk - lk))
for k in sorted(bk - lk)[:20]:
    print('   -', k)

# 值与 main 不同的 key（我们改过文案）
diff = [k for k in (mk & lk) if main['strings'][k] != latest['strings'][k]]
print('\nvalue differs from main:', len(diff))
for k in diff[:15]:
    print('   ~', k)
