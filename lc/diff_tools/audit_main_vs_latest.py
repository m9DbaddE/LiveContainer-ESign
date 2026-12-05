"""Audit: which customization from `main` (old lineage) is missing in `latest`?

For every file:
  main_ver      = blob in `main`
  latest_ver    = blob in `latest`
  upstream_ver  = blob in `upstream/main`
Classify:
  SAME          main == latest                          -> nothing to do
  LOST          latest == upstream, main != upstream     -> our edit vanished
  BOTH          latest != upstream, main != latest       -> both sides edited, needs hunk review
  NEW           main lacks file (upstream added it)      -> informational
"""
import subprocess, sys, os, io, json

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
os.chdir(r'C:\Users\user\Documents\deepseek-harness\default-workspace\lc\LiveContainer')


def ls(tree):
    out = subprocess.run(['git', 'ls-tree', '-r', '--name-only', tree],
                         capture_output=True, text=True, encoding='utf-8').stdout
    return set(l for l in out.splitlines() if l.strip())


def blob(tree, path):
    r = subprocess.run(['git', 'rev-parse', f'{tree}:{path}'],
                       capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else None


main_files = ls('main')
latest_files = ls('latest')
up_files = ls('upstream/main')

allf = sorted(main_files | latest_files | up_files)
rows = []
for f in allf:
    m = blob('main', f)
    l = blob('latest', f)
    u = blob('upstream/main', f)
    if m == l:
        continue
    if m is None:
        cat = 'NEW-UPSTREAM'      # only upstream/latest has it
    elif u is None:
        cat = 'ONLY-OURS'         # file exists in main but not upstream
    elif l == u:
        cat = 'LOST'              # our edit is gone, file back to upstream state
    else:
        cat = 'BOTH'
    rows.append((cat, f, m, l, u))

buckets = {}
for cat, f, m, l, u in rows:
    buckets.setdefault(cat, []).append(f)

for cat in ('LOST', 'BOTH', 'ONLY-OURS', 'NEW-UPSTREAM'):
    fs = buckets.get(cat, [])
    print(f'### {cat} ({len(fs)})')
    for f in fs:
        print('   ', f)
    print()

json.dump({'LOST': buckets.get('LOST', []), 'BOTH': buckets.get('BOTH', []),
           'ONLY-OURS': buckets.get('ONLY-OURS', []),
           'NEW-UPSTREAM': buckets.get('NEW-UPSTREAM', [])},
          open('lc/diff_tools/out/audit_buckets.json', 'w', encoding='utf-8'),
          ensure_ascii=False, indent=1)
print('total differing:', len(rows))
