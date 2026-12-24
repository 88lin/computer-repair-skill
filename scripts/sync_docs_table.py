#!/usr/bin/env python3
"""单独重建中文官网的无 JavaScript 回退表格。完整站点构建也会同步此表格。"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import build_site


def main() -> int:
    data = build_site.load_js_object(build_site.SITE_DATA, "CRS_DATA")
    page = build_site.ZH_PAGE.read_text(encoding="utf-8")
    rebuilt = build_site.sync_chinese_table(page, data)
    if rebuilt != page:
        build_site.ZH_PAGE.write_text(rebuilt, encoding="utf-8", newline="\n")
    print(f"回退表格已同步：{len(data['playbooks'])} 行")
    return 0


if __name__ == "__main__":
    sys.exit(main())
