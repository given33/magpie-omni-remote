"""Select the newest installed stable Xcode 26 or an available iOS 17+ iPhone."""
import argparse
import json
from pathlib import Path
import re
import sys


def xcode(apps):
    versions = []
    for app in apps.glob('Xcode_26*.app'):
        match = re.fullmatch(r'Xcode_(26(?:\.\d+){0,2})\.app', app.name)
        if match and (app / 'Contents/Developer/usr/bin/xcodebuild').is_file():
            versions.append((tuple(map(int, match[1].split('.'))), str(app)))
    if not versions:
        raise ValueError('No stable Xcode 26 in Applications')
    return max(versions)[1]


def simulator(devices):
    candidates = []
    for runtime, items in devices.items():
        match = re.fullmatch(r'com\.apple\.CoreSimulator\.SimRuntime\.iOS-(\d+(?:-\d+)*)', runtime)
        if not match:
            continue
        version = tuple(map(int, match[1].split('-')))
        for item in items:
            if (version[0] >= 17 and item['isAvailable'] and
                    item.get('deviceTypeIdentifier', '').startswith('com.apple.CoreSimulator.SimDeviceType.iPhone-')):
                candidates.append((version, item['udid']))
    if not candidates:
        raise ValueError('No available iPhone simulator with an iOS 17+ runtime')
    return max(candidates)[1]


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('select', choices=('xcode', 'simulator'))
    if parser.parse_args().select == 'xcode':
        print(xcode(Path('/Applications')))
    else:
        print(simulator(json.load(sys.stdin)['devices']))
