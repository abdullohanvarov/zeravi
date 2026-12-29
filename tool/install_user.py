#!/usr/bin/env python3
"""Install the built release bundle for the current user, or remove it."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
DATA = Path(os.environ.get('XDG_DATA_HOME') or Path.home() / '.local/share')
APP = Path.home() / '.local/opt/zeravi'
LINK = Path.home() / '.local/bin/zeravi'
COMPLETION = DATA / 'bash-completion/completions/zeravi'
ICON = DATA / 'icons/hicolor/scalable/apps/zeravi.svg'


def refresh(entry_path):
    if shutil.which('update-desktop-database'):
        subprocess.run(['update-desktop-database', str(entry_path.parent)], check=False)
    # KDE only notices added or removed files, so a rewritten entry stays cached.
    if shutil.which('kbuildsycoca6'):
        subprocess.run(['kbuildsycoca6'], check=False, stderr=subprocess.DEVNULL)


def remove(entry_path):
    if APP.exists():
        shutil.rmtree(APP)
    for path in (LINK, COMPLETION, entry_path, ICON):
        path.unlink(missing_ok=True)
    refresh(entry_path)
    print('Removed Zeravi. Saved servers and settings were kept in', DATA / 'com.example.zeravi')


def install(entry_path, icon):
    machine = {'x86_64': 'x64', 'aarch64': 'arm64'}[os.uname().machine]
    bundle = ROOT / 'build/linux' / machine / 'release/bundle'
    if not (bundle / 'zeravi').is_file():
        raise SystemExit('No release bundle found. Run flutter build linux --release first.')
    if LINK.exists() and not LINK.is_symlink():
        raise SystemExit(f'{LINK} exists and is not a link; move it away first.')
    # Copy beside the target first, so a failed copy leaves the old version working.
    fresh = APP.with_name('zeravi.new')
    if fresh.exists():
        shutil.rmtree(fresh)
    APP.parent.mkdir(parents=True, exist_ok=True)
    shutil.copytree(bundle, fresh)
    shutil.copytree(ROOT / 'cli', fresh / 'cli', symlinks=True, ignore=shutil.ignore_patterns('__pycache__'))
    if APP.exists():
        shutil.rmtree(APP)
    fresh.rename(APP)
    LINK.parent.mkdir(parents=True, exist_ok=True)
    LINK.unlink(missing_ok=True)
    LINK.symlink_to(APP / 'cli/zeravi')
    COMPLETION.parent.mkdir(parents=True, exist_ok=True)
    COMPLETION.write_text(subprocess.run([str(LINK), 'completion', 'bash'], check=True, text=True, capture_output=True).stdout)
    ICON.parent.mkdir(parents=True, exist_ok=True)
    # A new file, so desktops notice that the picture changed.
    ICON.unlink(missing_ok=True)
    shutil.copy(ROOT / 'packaging/linux/zeravi.svg', ICON)
    entry = (ROOT / 'packaging/linux/com.example.zeravi.desktop').read_text()
    entry = entry.replace('/opt/zeravi/zeravi', str(APP / 'zeravi')).replace('Icon=zeravi', f'Icon={icon}')
    entry_path.parent.mkdir(parents=True, exist_ok=True)
    entry_path.unlink(missing_ok=True)
    entry_path.write_text(entry)
    refresh(entry_path)
    print('Installed Zeravi in', APP)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--remove', action='store_true')
    parser.add_argument('--icon', default='zeravi', help='Icon name for the menu entry')
    parser.add_argument('--entry', default='com.example.zeravi',
                        help='Menu entry name, to keep an existing panel shortcut working')
    options = parser.parse_args()
    entry_path = DATA / 'applications' / f'{options.entry}.desktop'
    if options.remove:
        remove(entry_path)
    else:
        install(entry_path, options.icon)
