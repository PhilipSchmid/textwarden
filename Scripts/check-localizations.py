#!/usr/bin/env python3
"""Check that every interface language has the same resources and format arguments."""
import json
import re
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
ARGUMENT = re.compile(r'%(?:\d+\$)?(?:lld|llu|ld|zu|@|d|i|u|\.\d+f|f|%)|\$\d+')
errors = []


def read(path):
    return json.loads(path.read_text(encoding='utf-8'))


def compare(label, actual, expected):
    if actual != expected:
        errors.append(f'{label}: missing {sorted(expected - actual)}, extra {sorted(actual - expected)}')


def arguments(key, value, label):
    source, translated = ARGUMENT.findall(key), ARGUMENT.findall(value)

    def sequential(tokens):
        return [token for token in tokens if token.startswith('%') and token != '%%' and '$' not in token]

    if sorted(source) != sorted(translated) or sequential(source) != sequential(translated):
        errors.append(f'{label}: wrong format arguments for {key!r}')


def main():
    codes = set(re.findall(r'\("([a-z]{2,3}(?:-[A-Za-z]+)?)", "', (ROOT / 'Sources/UI/DisplayLanguage.swift').read_text()))
    for path in sorted((ROOT / 'Sources').glob('*.xcstrings')):
        for key, entry in read(path)['strings'].items():
            localized = entry.get('localizations', {})
            compare(f'{path.name} {key!r}', set(localized) | {'en'}, codes)
            source = localized.get('en', {}).get('stringUnit', {}).get('value', key)
            for code, translation in localized.items():
                if 'stringUnit' in translation:
                    unit = translation['stringUnit']
                    if unit['state'] != 'translated' or not unit['value']:
                        errors.append(f'{code}: unfinished translation of {key!r}')
                    arguments(source, unit['value'], f'{path.name} {code}')
                elif 'other' not in translation.get('variations', {}).get('plural', {}):
                    errors.append(f'{code}: missing plural fallback for {key!r}')

    browser = ROOT / 'BrowserExtension/_locales'
    english = read(browser / 'en/messages.json')
    browser_codes = set()
    for path in [*browser.glob('*/messages.json'), *(browser.parent / 'app-locales').glob('*/messages.json')]:
        code = path.parent.name
        browser_codes.add({'pt_BR': 'pt-BR', 'pt_PT': 'pt-PT', 'zh_CN': 'zh-Hans'}.get(code, code))
        messages = read(path)
        compare(str(path.relative_to(ROOT)), set(messages), set(english))
        for key in messages.keys() & english.keys():
            arguments(english[key]['message'], messages[key]['message'], f'browser {code}')
    compare('browser languages', browser_codes, codes)

    guides = {p.stem: read(p) for p in (ROOT / 'Resources/HelpTranslations').glob('*.json')}
    compare('Help languages', set(guides) | {'en'}, codes)
    help_keys = set().union(*(set(guide) for guide in guides.values()))
    for code, guide in guides.items():
        compare(f'Help {code}', set(guide), help_keys)
    if errors:
        raise SystemExit('\n'.join(errors))
    print(f'Localization resources agree across {len(codes)} display languages.')


if __name__ == '__main__':
    main()
