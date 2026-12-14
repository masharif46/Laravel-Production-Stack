#!/usr/bin/env python3
"""Static checks for generated scripts; no embedded code is executed."""
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / 'install.sh').read_text()
for name, label in [('backup.sh', 'BACKUP_V1_SCRIPT'), ('restore.sh', 'RESTORE_V1_SCRIPT')]:
    matches = re.findall(r"(?m)^.*<<'" + label + r"'\n([\s\S]*?)^" + label + r"$", source)
    if len(matches) != 1 or matches[0] != (ROOT / name).read_text():
        sys.exit(f'Embedded helper differs: {name}')
    print(f'Embedded helper matches: {name}')

counts = {'bash': 0, 'python': 0, 'php': 0}
for file in (ROOT / 'install.sh', ROOT / 'backup.sh'):
    text = file.read_text()
    # Named literal heredocs only. Dynamic config/SQL/Blade are not executed or validated here.
    for match in re.finditer(r"(?m)^.*<<'(?P<label>SH|PY|PYNG|PYCODE|PHP|BACKUP_V1_SCRIPT|RESTORE_V1_SCRIPT)'\n(?P<body>[\s\S]*?)^(?P=label)$", text):
        label, body = match.group('label', 'body')
        origin = f'{file.name}:{text.count(chr(10), 0, match.start()) + 1}'
        if label.startswith('PY'):
            compile(body, origin, 'exec')
            counts['python'] += 1
        elif label == 'PHP':
            subprocess.run(['php', '-l'], input=body, text=True, check=True, stdout=subprocess.DEVNULL)
            counts['php'] += 1
        else:
            subprocess.run(['bash', '-n'], input=body, text=True, check=True)
            counts['bash'] += 1
# Some Python blocks are nested within quoted shell heredocs. Validate those independently too.
for m in re.finditer(r"(?m)^.*<<'(?P<label>PY|PYNG|PYCODE)'\n(?P<body>[\s\S]*?)^(?P=label)$", source):
    compile(m.group('body'), 'install.sh:embedded-python', 'exec')
print('Embedded Bash/Python/PHP syntax checks:', counts)
if min(counts.values()) < 1:
    sys.exit('Unexpected empty language coverage')
