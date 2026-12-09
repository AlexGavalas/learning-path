"""Exercise the HTTP contract without a JS runtime or third-party packages."""

import html.parser
import http.cookiejar
import os
import json
from pathlib import Path
import unittest
import urllib.error
import urllib.parse
import urllib.request

BASE_URL = os.environ.get("POC_BASE_URL", "http://localhost:8080")
CATALOG = json.loads((Path(__file__).parent / "content/catalog.json").read_text())
NOTE_COUNT = sum(entry["collection"] == "notes" for entry in CATALOG["entries"])


class Forms(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.inputs = {}
        self.scripts = []

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "input" and attrs.get("name"):
            self.inputs[attrs["name"]] = attrs.get("value", "")
        if tag == "script":
            self.scripts.append(attrs)


class HttpContract(unittest.TestCase):
    def setUp(self):
        self.cookies = http.cookiejar.CookieJar()
        self.client = urllib.request.build_opener(
            urllib.request.HTTPCookieProcessor(self.cookies)
        )

    def get(self, path):
        response = self.client.open(BASE_URL + path)
        return response, response.read().decode()

    def theme_form(self, path="/"):
        _, body = self.get(path)
        forms = Forms()
        forms.feed(body)
        return {key: value for key, value in forms.inputs.items() if key != "q"}

    def post_theme(self, fields):
        data = urllib.parse.urlencode(fields).encode()
        response = self.client.open(BASE_URL + "/api/theme-toggle", data)
        return response, response.read().decode()

    def test_ssr_and_search_form(self):
        response, body = self.get("/")
        self.assertIn("text/html", response.headers["Content-Type"])
        self.assertIn('action="/" method="get"', body)
        self.assertIn('href="/notes/golang"', body)
        self.assertIn('href="/notes/code-quality"', body)
        self.assertIn('href="/notes/linux"', body)
        parser = Forms()
        parser.feed(body)
        self.assertEqual(parser.scripts, [])
        self.assertIn("default-src 'none'", response.headers["Content-Security-Policy"])
        self.assertEqual(response.headers["Cache-Control"], "private, no-store")

    def test_published_content_rendered_as_html(self):
        for slug, title in [("golang", "Golang"), ("code-quality", "Code quality"), ("linux", "Linux")]:
            with self.subTest(slug=slug):
                _, body = self.get("/notes/" + slug)
                self.assertIn('<h1 class="article-title">' + title + "</h1>", body)
                self.assertIn("<h2 ", body)
                self.assertIn("<ul>", body)
                self.assertNotIn("published: true", body)

    def test_literal_search_and_empty_state(self):
        _, body = self.get("/?q=Go+by+Example")
        self.assertIn("1 notes matching", body)
        self.assertIn('href="/notes/golang"', body)
        self.assertNotIn('href="/notes/linux"', body)
        _, body = self.get("/?q=%25")
        expected = sum(entry["collection"] == "notes" and any("%" in line for line in entry["search_text"].splitlines() if line and line != "---" and not line.startswith("#")) for entry in CATALOG["entries"])
        self.assertIn(f"{expected} notes matching", body)
        _, body = self.get("/?q=%20%20")
        self.assertIn(f"{NOTE_COUNT} published notes", body)

    def test_query_is_escaped(self):
        _, body = self.get("/?" + urllib.parse.urlencode({"q": '<script>alert("x")</script>'}))
        self.assertNotIn("<script>", body)
        self.assertIn("&lt;script&gt;", body)

    def test_theme_round_trip_preserves_search(self):
        path = "/?q=Go+by+Example"
        fields = self.theme_form(path)
        self.assertEqual(fields["return_to"], path)
        response, body = self.post_theme(fields)
        self.assertEqual(response.url, BASE_URL + path)
        self.assertIn('data-theme="dark"', body)
        theme_cookie = next(cookie for cookie in self.cookies if cookie.name == "theme")
        self.assertEqual(theme_cookie.value, "dark")
        self.assertEqual(theme_cookie.path, "/")
        _, body = self.post_theme(self.theme_form("/notes/linux"))
        self.assertIn('data-theme="light"', body)

    def test_theme_rejects_missing_csrf(self):
        with self.assertRaises(urllib.error.HTTPError) as error:
            self.post_theme({"return_to": "/"})
        self.assertEqual(error.exception.code, 400)
        error.exception.close()
        self.assertFalse(any(cookie.name == "theme" for cookie in self.cookies))

    def test_theme_rejects_invalid_csrf(self):
        fields = self.theme_form()
        fields["dream.csrf"] = "invalid"
        with self.assertRaises(urllib.error.HTTPError) as error:
            self.post_theme(fields)
        self.assertEqual(error.exception.code, 400)
        error.exception.close()

    def test_external_redirects_are_not_allowed(self):
        for target in ["https://example.com", "//example.com", "/\\example.com", "/notes/unknown"]:
            with self.subTest(target=target):
                fields = self.theme_form()
                fields["return_to"] = target
                response, _ = self.post_theme(fields)
                self.assertEqual(response.url, BASE_URL + "/")

    def test_unknown_and_unpublished_notes_are_404(self):
        for path in ["/notes/ocaml", "/notes/missing", "/missing"]:
            with self.subTest(path=path):
                with self.assertRaises(urllib.error.HTTPError) as error:
                    self.get(path)
                self.assertEqual(error.exception.code, 404)
                error.exception.close()

    def test_css_and_health(self):
        response, css = self.get("/styles.css")
        self.assertIn("text/css", response.headers["Content-Type"])
        self.assertIn(":root", css)
        _, body = self.get("/healthz")
        self.assertEqual(body, "ok\n")

    def test_collection_navigation_and_articles(self):
        for listing, article, title in [
            ("/summaries", "/summary/advanced-git-tips-and-tricks", "Advanced git tips and tricks"),
            ("/blog", "/blog/node-test-runner-2024", "Node.js test runner in 2024"),
        ]:
            with self.subTest(listing=listing):
                _, body = self.get(listing)
                self.assertIn('href="' + article + '"', body)
                self.assertIn('href="' + listing + '" aria-current="page"', body)
                _, body = self.get(article)
                self.assertIn('<h1 class="article-title">' + title + '</h1>', body)
                self.assertIn("Created at", body)
                self.assertIn("Updated at", body)
                self.assertIn("<pre ", body)
                self.assertIn("content-style-", body)
                self.assertNotIn(' style="', body)

    def test_local_font_and_theme_assets(self):
        font = self.client.open(BASE_URL + "/fonts/lexend-latin-400-normal.woff2")
        self.assertEqual(font.headers["Content-Type"], "font/woff2")
        self.assertEqual(font.read(4), b"wOF2")
        font.close()
        for path in ["/moon.svg", "/sun.svg"]:
            response, body = self.get(path)
            self.assertIn("image/svg+xml", response.headers["Content-Type"])
            self.assertIn("<svg", body)


if __name__ == "__main__":
    unittest.main(verbosity=2)
