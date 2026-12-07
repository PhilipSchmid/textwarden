#!/usr/bin/env python3
"""Render the bundled Help translations with the links and examples from the English guides."""
import html
import json
import re
from html.parser import HTMLParser
from pathlib import Path


class HelpPage(HTMLParser):
    def __init__(self, language, translations):
        super().__init__(convert_charrefs=True)
        self.language = language
        self.translations = translations
        self.parts = []
        self.literal = 0

    def translate(self, key):
        if not self.translations.get(key):
            raise ValueError(f'Missing {self.language} Help translation: {key!r}')
        return self.translations[key]

    def handle_starttag(self, tag, attrs):
        out = []
        for name, value in attrs:
            if name == 'lang' and tag == 'html':
                value = self.language
            elif name == 'alt' and value:
                value = self.translate(value)
            elif name in ('href', 'src', 'srcset') and value and (value == 'style.css' or value.startswith('docs/screenshots/')):
                value = '../en.lproj/' + value
            if value is None:
                out.append(name)
            else:
                out.append(f'{name}="{html.escape(value, quote=True)}"')
        if tag == 'html' and self.language in ('ar', 'arz', 'fa', 'ur'):
            out.append('dir="rtl"')
        self.parts.append('<' + ' '.join([tag, *out]) + '>')
        if tag in ('pre', 'code', 'kbd', 'samp', 'script', 'style'):
            self.literal += 1

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)

    def handle_endtag(self, tag):
        if tag in ('pre', 'code', 'kbd', 'samp', 'script', 'style'):
            self.literal -= 1
        self.parts.append(f'</{tag}>')

    def handle_data(self, data):
        key = ' '.join(data.split())
        if key and not self.literal:
            data = re.match(r'^\s*', data)[0] + self.translate(key) + re.search(r'\s*$', data)[0]
        self.parts.append(html.escape(data, quote=False))

    def handle_decl(self, decl):
        self.parts.append(f'<!{decl}>')

    def handle_comment(self, data):
        self.parts.append(f'<!--{data}-->')


def build():
    root = Path(__file__).resolve().parents[1] / 'Resources'
    resources = root / 'TextWarden.help/Contents/Resources'
    for file in sorted((root / 'HelpTranslations').glob('*.json')):
        translations = json.loads(file.read_text())
        destination = resources / (file.stem + '.lproj')
        destination.mkdir(exist_ok=True)
        for source in (resources / 'en.lproj').glob('*.html'):
            parser = HelpPage(file.stem, translations)
            parser.feed(source.read_text())
            parser.close()
            (destination / source.name).write_text(''.join(parser.parts))


if __name__ == '__main__':
    build()
