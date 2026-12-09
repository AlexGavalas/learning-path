# Ochre 1.1.0 capture fix

`ochre-zero-width-captures.patch` applies to the opam checksum-verified Ochre
1.1.0 source. The Docker compiler stage builds that patched package; do not use
an unpatched host installation for compilation.

The reference comparison exposed these upstream TextMate compatibility issues:

- A zero-width JavaScript lookahead has captures beyond the matched region
  (`export const $activeCell = ...`). Ignore captures outside the match and
  captures whose clipped interval is empty.
- A CSS selector capture retokenizes the name after a punctuation capture
  (`.anchor`). Flush completed enclosing captures before retokenizing the next
  capture, preserving their scopes and monotonically increasing boundaries.

- Retokenized capture results are already ordered: filter their prefix rather
  than stopping at the first token, preserving shell numeric captures.
- Compile regexes with `CAPTURE_GROUP` so mixed named/numbered Haskell groups
  retain the same indices as VS Code's Oniguruma configuration.
- End-pattern backreferences include the last begin capture (`</script>` in Vue).
- Resolve cross-grammar repository references such as `text.html.basic#attribute`
  so Vue's `setup` attribute receives the HTML grammar's scopes.

`compiler_test.ml` covers these cases, plus JSX/Vue. The complete reference-export
comparison checks the computed style of every code character, rather than only
checking that tokenization no longer raises.

Upstream: https://github.com/davesnx/ochre/tree/1.1.0
The patch modifies MIT-licensed code; the upstream license is reproduced below.

MIT License

Copyright (c) 2026 David Sancho

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
