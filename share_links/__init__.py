# Copyright (c) 2026 Krzysztof Rudnicki
"""Public share links for the dufs cloud.

A small HTTP service beside dufs. Caddy sends it every request under
``/_s/``. A logged-in owner creates a link for some cloud paths; anyone who
holds the link can then view and download just those paths, with no login.
"""
