#!/usr/bin/env python3
"""
Fetches CC0 PBR materials and 3D furniture/prop models from the Poly Haven public API
into a local out-of-repo cache (~/.cache/looking-glass-cc0) at build time.
No downloaded CC0 assets are ever committed to the public git repository.
"""

from __future__ import annotations

import json
import urllib.request
from pathlib import Path

CACHE_ROOT = Path.home() / ".cache" / "looking-glass-cc0"
USER_AGENT = "TheLookingGlass-ArtBuilder/0.1 (CC0 asset fetcher)"


def _fetch_json(url: str) -> dict:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=20) as resp:
        return json.loads(resp.read().decode("utf-8"))


def _download_file(url: str, dest: Path) -> Path:
    if dest.is_file() and dest.stat().st_size > 0:
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=60) as resp:
        tmp = dest.with_suffix(dest.suffix + ".tmp")
        tmp.write_bytes(resp.read())
        tmp.replace(dest)
    return dest


def fetch_texture_maps(asset_id: str, resolution: str = "2k") -> dict[str, Path]:
    """Downloads Diffuse, Roughness, Normal (GL), and Displacement maps for a Poly Haven CC0 texture."""
    out_dir = CACHE_ROOT / "textures" / asset_id / resolution
    manifest_file = out_dir / "_fetched.json"
    if manifest_file.is_file():
        saved = json.loads(manifest_file.read_text(encoding="utf-8"))
        paths = {k: Path(v) for k, v in saved.items()}
        if all(p.is_file() for p in paths.values()):
            return paths

    files_api = _fetch_json(f"https://api.polyhaven.com/files/{asset_id}")
    wanted = {
        "diff": ("Diffuse", "jpg"),
        "rough": ("Rough", "jpg"),
        "nor_gl": ("nor_gl", "jpg"),
        "disp": ("Displacement", "png"),
    }
    downloaded: dict[str, Path] = {}
    for key, (api_name, pref_ext) in wanted.items():
        node = files_api.get(api_name)
        if not isinstance(node, dict):
            continue
        res_node = node.get(resolution) or node.get("2k") or node.get("1k")
        if not isinstance(res_node, dict):
            continue
        fmt_node = res_node.get(pref_ext) or res_node.get("jpg") or res_node.get("png") or res_node.get("exr")
        if not isinstance(fmt_node, dict) or "url" not in fmt_node:
            continue
        url = fmt_node["url"]
        ext = Path(url.split("?")[0]).suffix or f".{pref_ext}"
        dest = out_dir / f"{asset_id}_{key}{ext}"
        downloaded[key] = _download_file(url, dest)

    if downloaded:
        out_dir.mkdir(parents=True, exist_ok=True)
        manifest_file.write_text(json.dumps({k: str(v) for k, v in downloaded.items()}, indent=2), encoding="utf-8")
    return downloaded


def fetch_model_gltf(asset_id: str, resolution: str = "2k") -> Path | None:
    """Downloads a Poly Haven CC0 3D model in glTF format (+ its linked .bin and textures)."""
    out_dir = CACHE_ROOT / "models" / asset_id / resolution
    gltf_path = out_dir / f"{asset_id}.gltf"
    if gltf_path.is_file() and gltf_path.stat().st_size > 0:
        return gltf_path

    files_api = _fetch_json(f"https://api.polyhaven.com/files/{asset_id}")
    gltf_root = files_api.get("gltf")
    if not isinstance(gltf_root, dict):
        return None
    res_node = gltf_root.get(resolution) or gltf_root.get("2k") or gltf_root.get("1k")
    if not isinstance(res_node, dict):
        return None
    entry = res_node.get("gltf")
    if not isinstance(entry, dict) or "url" not in entry:
        return None

    _download_file(entry["url"], gltf_path)
    includes = entry.get("include") or {}
    for rel_name, inc_info in includes.items():
        if isinstance(inc_info, dict) and "url" in inc_info:
            _download_file(inc_info["url"], out_dir / rel_name)
    return gltf_path


if __name__ == "__main__":
    print("Testing Poly Haven CC0 cache root:", CACHE_ROOT)
    for tex in ["large_sandstone_blocks", "stone_pavers", "velour_velvet"]:
        try:
            maps = fetch_texture_maps(tex, "2k")
            print(f"  texture {tex}: {list(maps.keys())}")
        except Exception as exc:
            print(f"  texture {tex} failed: {exc}")
    for mod in ["ArmChair_01", "Ottoman_01", "wooden_bookshelf_worn", "brass_candleholders", "vintage_oil_lamp"]:
        try:
            p = fetch_model_gltf(mod, "2k")
            print(f"  model {mod}: {p}")
        except Exception as exc:
            print(f"  model {mod} failed: {exc}")
