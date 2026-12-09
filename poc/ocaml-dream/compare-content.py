#!/usr/bin/env python3
"""Compare a reference export with a native export (Python standard library only).

HTML serialization and adjacent token boundaries may differ. Content, element
structure, URLs, heading IDs and the computed style of every code character may not. Exact whitespace characters,
positions and styles inside code blocks are compared.
"""
import argparse
import json
import re
from html.parser import HTMLParser
from pathlib import Path

VOID = {'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta', 'param', 'source', 'track', 'wbr'}
BLOCK = {'root', 'p', 'div', 'section', 'blockquote', 'ul', 'ol', 'li', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'pre', 'table', 'thead', 'tbody', 'tr', 'td', 'th', 'hr', 'iframe'}

class Tree(HTMLParser):
    def __init__(self, source):
        super().__init__(convert_charrefs=True)
        self.root = ['root', {}, []]
        self.stack = [self.root]
        self.feed(source)
        if len(self.stack) != 1:
            raise AssertionError('Unbalanced HTML')

    def handle_starttag(self, tag, attrs):
        node = [tag, dict(attrs), []]
        self.stack[-1][2].append(node)
        if tag not in VOID:
            self.stack.append(node)

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        if tag not in VOID:
            self.handle_endtag(tag)

    def handle_endtag(self, tag):
        if self.stack[-1][0] != tag:
            raise AssertionError(f'Unbalanced HTML: {tag} in {self.stack[-1][0]}')
        self.stack.pop()

    def handle_data(self, data):
        children = self.stack[-1][2]
        if children and isinstance(children[-1], str):
            children[-1] += data
        else:
            children.append(data)


def stylesheet(path):
    return {name: dict(re.findall(r'([\w-]+):\s*([^;]+);', body))
            for name, body in re.findall(r'\.([\w-]+)\s*\{([^}]+)\}', path.read_text())}


def canonical(node, css):
    if isinstance(node, str):
        return re.sub(r'\s+', ' ', node)
    tag, attrs, children = node
    if tag == 'pre':
        chars = []
        def walk(part, inherited):
            if isinstance(part, str):
                chars.extend((char, tuple(sorted(inherited.items()))) for char in part)
                return
            _, attributes, contents = part
            style = inherited.copy()
            for name in attributes.get('class', '').split():
                style.update(css.get(name, {}))
            for child in contents:
                walk(child, style)
        walk(node, {})
        pre_style = {}
        for name in attrs.get('class', '').split():
            pre_style.update(css.get(name, {}))
        return ['pre', sorted((k, v) for k, v in attrs.items() if k != 'class'), sorted(pre_style.items()), chars]
    result = []
    for i, child in enumerate(children):
        if isinstance(child, str) and not child.strip():
            # Formatting whitespace between block elements is not a text node
            # visible to readers. Preserve spacing between inline elements.
            previous = children[i - 1] if i else None
            following = children[i + 1] if i + 1 < len(children) else None
            if tag in BLOCK and (previous is None or following is None
                                or isinstance(previous, list) and previous[0] in BLOCK
                                or isinstance(following, list) and following[0] in BLOCK):
                continue
        result.append(canonical(child, css))
    return [tag, sorted(attrs.items()), result]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('reference', type=Path)
    parser.add_argument('native', type=Path)
    parser.add_argument('--published', action='store_true')
    args = parser.parse_args()
    reference = json.loads((args.reference / 'content/catalog.json').read_text())
    reference_inventory = {entry['body_file'] for entry in reference['entries']}
    if args.published:
        drafts = [entry for entry in reference['entries'] if entry.get('draft')]
        reference = {'entries': [entry for entry in reference['entries'] if not entry.get('draft')],
                     'excluded': [{key: entry[key] for key in ('source_file', 'collection', 'slug')} for entry in drafts],
                     'version': reference['version']}
    native = json.loads((args.native / 'content/catalog.json').read_text())
    if reference != native:
        for key in reference.keys() | native.keys():
            if reference.get(key) != native.get(key):
                print(f'Catalog differs: {key}')
        raise SystemExit(1)
    for path in (args.reference, args.native):
        actual = {file.relative_to(path / 'content').as_posix() for file in (path / 'content/rendered').rglob('*.html')}
        expected = reference_inventory if path == args.reference else {entry['body_file'] for entry in reference['entries']}
        if actual != expected:
            raise AssertionError(f'Unexpected rendered file inventory: {path}')
    styles = [stylesheet(path / 'public/content.css') for path in (args.reference, args.native)]
    failures = []
    for entry in reference['entries']:
        name = entry['body_file']
        trees = [canonical(Tree((path / 'content' / name).read_text()).root, css)
                 for path, css in zip((args.reference, args.native), styles)]
        if trees[0] != trees[1]:
            failures.append(name)
            # Store inspectable canonical trees; code character/style pairs make
            # the first actual colour difference easy to locate in a diff.
            for suffix, tree in zip(('reference', 'native'), trees):
                (args.native / f'difference-{Path(name).stem}-{suffix}.json').write_text(json.dumps(tree, ensure_ascii=False, indent=2) + '\n')
    if failures:
        print('Content/style differences:\n' + '\n'.join(failures))
        raise SystemExit(1)
    print(f"Matched catalog, HTML and every highlighted character for {len(reference['entries'])} articles")

if __name__ == '__main__':
    main()
