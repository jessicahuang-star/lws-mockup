# LWS SaaS Mockup 專案指示

- 在這個資料夾工作時,一律先依照 `coolbe-lws-mockup` skill 的流程(`~/.claude/skills/coolbe-lws-mockup/SKILL.md`),裡面有完整的模組地圖(2.x 使用者 ~ 9.x 郵件)、定位/驗證/部署步驟與 Figma 同步慣例。
- **絕不整檔讀取 `index.html`**:這是約 1.2MB、18,500+ 行的單頁應用,整檔 Read 會直接撐爆 context。一律先 `grep -n 'id="page-X.Y"'` 定位目標區段的起訖行號,再用 Read 的 offset/limit 只讀該區段。
- **部署**(使用者明確說「部署」「上線」才做):
  ```bash
  ./deploy.sh "<html檔完整路徑>"                      # 整支後台 mockup → index.html
  ./deploy.sh "<原型檔完整路徑>" <模組名>-prototype.html  # 模組原型 → 自己的主檔
  ```
  會把檔案放到主檔位置、commit、push,約 30 秒後 GitHub Pages 生效:https://jessicahuang-star.github.io/lws-mockup/ (原型在 `…/lws-mockup/<模組名>-prototype.html`)。**部署原型一定要給第二個參數**,否則會整支蓋掉後台 mockup(腳本對檔名含 `prototype` 的檔案有防呆)。腳本只提交這次部署的檔案,不會把資料夾裡其他未提交的改動推上去。
- **修改處註解慣例**:用 `<!-- ===== [修改開始] ... ===== -->` 標記本次改動的區段,沿用既有寫法,方便下次定位與 code review。
- **檔案規則(2026-11-23 定案)**:主檔固定檔名、只放最新版,不加 V1/V2/`_備份_`/`_backup_` 字樣;被覆蓋的舊版搬到同層 `archive/<主檔名>_YYYY-MM-DD_HHMM.html`。`deploy.sh` 部署時會自動做這件事;手動改檔前也照這個規則先封存。
