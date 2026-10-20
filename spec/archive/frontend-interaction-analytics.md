# 前端串接說明：互動分析

依後端程式整理（2026-10-06）。本文是後台「應用 → 互動分析」頁要串接的 API：10 支端點的請求參數、回應欄位、錯誤處理，以及畫面要自己處理的狀態。資料來自 LINE WORKS 稽核記錄，只有誰、何時、幾則、內外部、哪個頻道，沒有訊息本文。成功時回應外層是 `{ "message": "", "data": … }`；實際欄位以環境回應為準。

- **端點**：10 支（讀取 7、寫入 3）
- **權限**：`interaction-analytics` 的 `view`／`edit`
- **路徑前綴**：`/api`，全部需要後台登入

讀表格時的符號：

- 型別欄的 `… | null` 表示該欄位可能是 `null`。
- 參數表的「必填」表示一定要有值；「必須出現」表示 body 裡一定要有這個鍵，但值可以是 `null`。

> **OpenAPI 提醒**　Scribe 的 `@response` 範例是手寫的，清單每一列的範例比實際回應少 19 個欄位（`lifecycle`、`relation`、`customer_*`、`evidence`、`review_status`、`actionable_signals`、`owner_name_inferred` 等），明細少 7 個。依 OpenAPI 產出的型別會缺這些欄位，欄位請以本文為準。

## 目錄

- [1. 開始之前](#1-開始之前)
  - [1.1 驗證與權限](#11-驗證與權限)
  - [1.2 回應格式與錯誤](#12-回應格式與錯誤)
  - [1.3 時間區間](#13-時間區間)
  - [1.4 門檻覆寫參數](#14-門檻覆寫參數)
  - [1.5 未開通與回補中](#15-未開通與回補中)
- [2. 端點總表](#2-端點總表)
- [3. 讀取端點](#3-讀取端點)
  - [3.1 總覽](#31-總覽)
  - [3.2 對話清單](#32-對話清單)
  - [3.3 對話明細](#33-對話明細)
  - [3.4 處理紀錄](#34-處理紀錄)
  - [3.5 同仁負載](#35-同仁負載)
  - [3.6 逐日趨勢](#36-逐日趨勢)
  - [3.7 判定門檻](#37-判定門檻)
- [4. 寫入端點](#4-寫入端點)
  - [4.1 對話命名](#41-對話命名)
  - [4.2 對話資料](#42-對話資料)
  - [4.3 記錄處理結果](#43-記錄處理結果)
- [5. 字典](#5-字典)
  - [5.1 訊號](#51-訊號)
  - [5.2 處理狀態](#52-處理狀態)
  - [5.3 其他值域](#53-其他值域)
  - [5.4 TypeScript 版本](#54-typescript-版本)
- [6. 常見流程](#6-常見流程)
  - [6.1 開啟頁面](#61-開啟頁面)
  - [6.2 處理一條對話](#62-處理一條對話)
  - [6.3 編輯對話資料](#63-編輯對話資料)
  - [6.4 調整門檻](#64-調整門檻)
- [7. 串接檢查](#7-串接檢查)
- [8. 目前沒有的](#8-目前沒有的)

## 1. 開始之前

*五件所有端點共通的事*

### 1.1 驗證與權限

所有端點都要帶後台登入取得的 JWT，與其他後台 API 相同。租戶由 token 對應的管理員帳號決定，沒有可傳的租戶參數。

**範例請求**

```bash
curl -s "$API/api/interaction/overview?from=2026-08-05&to=2026-09-03" \
  -H "Authorization: Bearer $TOKEN"
```

#### 權限

| 動作 | 端點 | 需要的權限 |
| --- | --- | --- |
| 讀取 | 7 支 `GET` | `interaction-analytics:view` |
| 寫入 | 2 支 `PATCH`、1 支 `POST` | `interaction-analytics:edit` |

超級管理員直接通過。要決定畫面顯示哪些控制項，讀 `GET /api/admin/auth/me` 的 `data.permissions["interaction-analytics"]`，例如 `{ "view": true, "edit": false, … }`。選單另外宣告了 `download`，目前沒有端點使用它。

權限不足回 403，`required_permission` 告訴你缺哪一項：

**403**

```json
{ "message": "權限不足", "required_permission": "interaction-analytics:edit" }
```

### 1.2 回應格式與錯誤

成功時外層是 `{ "message": "", "data": … }`，列表端點另有 `meta`。寫入成功的 `message` 會有一句中文（例如「已更新對話名稱」），讀取端點是空字串。失敗時 `data` 是 `null`。

判斷錯誤看 HTTP 狀態碼與 `errors` 的欄位名稱，不要比對 `message` 的文字。

| 狀態 | 何時 | body |
| --- | --- | --- |
| `401` | 沒帶 token 或 token 失效 | 沿用後台既有處理：續期或重新登入 |
| `403` | 權限不足；帳號未綁定組織 | `{ message, required_permission }`。帳號未綁定組織時只有 `message` |
| `404` | 對話不存在（別的租戶的 id 也是）；明細與寫入端點在未開通時 | `{ message: "對話不存在" \| "互動分析尚未開通", data: null }` |
| `409` | 記錄處理結果時 `evidence` 已過期 | `{ message, data: null }` |
| `422` | 欄位驗證失敗 | `{ message: 第一個錯誤, data: null, errors: { 欄位: [訊息] } }` |
| `422` | 門檻參數不合（超出範圍、非整數、未知訊號、帶了 `percentile`） | `{ message, data: null }`，**沒有 `errors`** |
| `500` | `from`／`to` 格式錯誤（後端沒有驗證） | 請前端在送出前擋掉，見下節 |

### 1.3 時間區間

- `from`、`to` 的格式是 `Y-m-d`，以租戶的業務時區解讀（預設 `+08:00`）。
- 未帶 `to` 就是最後一個完整匯入的日子（回應的 `imported_through`）。未帶 `from` 就是 `to` 往前 29 天，共 30 天。
- 今天永遠不在資料裡，因為還沒匯入。把今天畫進圖表，最後一根柱子會憑空矮一截。
- 回應的 `window` 是實際使用的區間，日期選擇器的預設值直接取它。
- 後端不驗證 `from`／`to`：格式錯誤會是 500，`from` 晚於 `to` 時結果沒有意義。

**區間示意**

| 前一期 | 本期 | 今天 |
| --- | --- | --- |
| `previous.from` → `previous.to`，與本期等長 | `window.from` → `window.to`，預設 30 天，`to` 預設是 `imported_through` | 尚未匯入，不在資料裡 |

只有 `overview` 會用到「前一期」，它是緊鄰在本期前面、長度相同的區間，不是上一個日曆月。

#### 時間欄位的格式

| 格式 | 欄位 |
| --- | --- |
| `UTC ISO 8601` | `first_event_at`、`last_event_at`、`until`、`decided_at`，例如 `2026-09-02T09:40:00.000000Z` |
| `Y-m-d 字串` | `last_active_on`、`daily[].date`、`trend[].date` 是租戶業務時區的日期，不要再轉時區；`evidence`、`participants[].first_seen_at`、`participants[].last_seen_at` 也是日期字串 |

### 1.4 門檻覆寫參數

訊號怎麼判由後端決定。使用者可以在這次查詢調整三個門檻，帶在 query string 上：

| 參數 | 型別 | 預設 | 意思 |
| --- | --- | --- | --- |
| `stale_days` | `integer 1–365` | `14` | 超過幾天沒有新互動算「很久沒動」 |
| `high_activity_floor` | `integer 1–100000` | `100` | 「訊息很多」的下限。實際門檻是 `max(下限, 外部對話事件量的 P90)` |
| `attention_signals` | `逗號分隔` | `unanswered,stale,high_activity` | 「需要注意」與風險率計入哪幾種訊號。可選 `unanswered`、`stale`、`high_activity`、`needs_info`，順序不影響結果 |

- **吃這三個參數的端點**：`overview`、`conversations`、`conversations/{id}`、`staff-load`、`thresholds`，以及 `POST conversations/{id}/decisions`。`trend` 與 `GET …/decisions` 不吃。
- 同一個畫面的所有請求要帶同一組值。分開帶的話數字對不起來，例如同仁的「活躍」加「很久沒動」不等於總數。
- 回應的 `thresholds.source` 是 `override` 時，畫面要標「已調整」。帶了覆寫的數字和別人看到的不能比較。
- 值不合一律 422，不會被忽略或夾回範圍。要用預設值就整個不帶；只傳逗號這類沒有有效值的 `attention_signals` 也是 422。
- 百分位固定 P90，不能調。帶 `percentile` 或 `high_activity_percentile` 回 422。

### 1.5 未開通與回補中

互動分析要由後端先開通並回補歷史資料，前端沒有開通端點。開通前每支端點都有定義好的回應，頁面要顯示「請先開通」而不是壞掉。

| 端點 | 未開通時 |
| --- | --- |
| `overview`、`thresholds` | 200，`data` 只有 `{ "enabled": false, "state": null, "data_from": null, "imported_through": null }` |
| `conversations`、`staff-load`、`trend`、`GET …/decisions` | 200，`data: []`，沒有 `meta` |
| `GET conversations/{id}`、兩支 `PATCH`、`POST decisions` | 404，`message: "互動分析尚未開通"` |

所以開頁時先呼叫 `overview`，用 `data.enabled` 決定要不要往下打其他端點。開通後 `state` 是下列其中一個：

| `state` | 意思 | 畫面 |
| --- | --- | --- |
| `ready` | 正常，每日匯入運作中 | 不用提示 |
| `pending_backfill` | 剛開通，還沒開始回補，資料可能是空的 | 「資料回補中」 |
| `backfilling` | 回補中。`data_from` 到 `imported_through` 之間可以看，歷史還不完整 | 「資料回補中」，並顯示資料範圍 |
| `paused` | 人工停用匯入。既有資料仍可查，但不會再更新 | 「匯入已暫停」，並顯示 `imported_through` |

`data_from` 是實際回補到的最早一天，更早的資料看不到。`imported_through` 在還沒匯入過時是 `null`，這時預設的 `to` 是昨天。

## 2. 端點總表

*點路徑跳到該端點；「建議用在」是依後端註解整理的畫面對應*

| 方法 | 路徑 | 權限 | 建議用在 |
| --- | --- | --- | --- |
| `GET` | [`/api/interaction/overview`](#31-總覽) | `view` | 第一屏：健康度、各訊號計數、較上期 |
| `GET` | [`/api/interaction/conversations`](#32-對話清單) | `view` | 對話表格、「先確認這些對話」佇列 |
| `GET` | [`/api/interaction/conversations/{id}`](#33-對話明細) | `view` | 明細頁（參與者、逐日）與編輯表單預設值 |
| `GET` | [`/api/interaction/conversations/{id}/decisions`](#34-處理紀錄) | `view` | 明細頁的處理紀錄 |
| `GET` | [`/api/interaction/staff-load`](#35-同仁負載) | `view` | 同仁負載表 |
| `GET` | [`/api/interaction/trend`](#36-逐日趨勢) | `view` | 逐日趨勢圖 |
| `GET` | [`/api/interaction/thresholds`](#37-判定門檻) | `view` | 門檻設定面板與分佈 |
| `PATCH` | [`/api/interaction/conversations/{id}/name`](#41-對話命名) | `edit` | 重新命名對話 |
| `PATCH` | [`/api/interaction/conversations/{id}/data`](#42-對話資料) | `edit` | 編輯對話資料（範圍、對象、追蹤、客戶、負責人） |
| `POST` | [`/api/interaction/conversations/{id}/decisions`](#43-記錄處理結果) | `edit` | 記錄處理結果 |

## 3. 讀取端點

*7 支 GET，需要 `interaction-analytics:view`*

### 3.1 總覽

`GET` `/api/interaction/overview`　權限 `interaction-analytics:view`

第一屏用。回健康度、各訊號的對話數，以及和前一個等長區間的比較。

#### 參數

| 名稱 | 位置 | 型別 | 說明 |
| --- | --- | --- | --- |
| `from` | `query` | `string` | 起日 `Y-m-d`。未帶＝`to` 往前 29 天 |
| `to` | `query` | `string` | 迄日 `Y-m-d`。未帶＝最後一個完整匯入的日子 |
| 門檻參數 | `query` | — | `stale_days`、`high_activity_floor`、`attention_signals`，見[門檻覆寫參數](#14-門檻覆寫參數) |

#### 回應 data

| 欄位 | 型別 | 說明 |
| --- | --- | --- |
| **開通狀態** |  |  |
| `enabled` | `boolean` | `false` 時只有這一組四個欄位，見[未開通與回補中](#15-未開通與回補中) |
| `state` | `string \| null` | 資料來源狀態 |
| `data_from` | `string \| null` | 資料從哪一天開始（實際回補到的最早一天） |
| `imported_through` | `string \| null` | 最後一個完整匯入的日子 |
| **區間與比較** |  |  |
| `window` | `{ from, to, days }` | 本次實際使用的區間 |
| `previous` | `object` | 前一個等長區間：`from`、`to`，加上與 `current` 相同的欄位 |
| `diff` | `object` | 本期減上期：`external_conversations`、`attention`、`messages` 是差值；`health_rate_points`、`risk_rate_points` 是百分點，任一邊是 `null` 時為 `null` |
| `thresholds` | `object` | 本次使用的門檻，欄位同[判定門檻](#37-判定門檻)的前半段 |
| **current：本期統計** |  |  |
| `current.conversations` | `integer` | 區間內有活動的對話數（只有一位參與者的頻道不算） |
| `current.external_conversations` | `integer` | 對外對話數，健康度與風險率的分母 |
| `current.internal_conversations` | `integer` | 對內對話數，含 Bot 頻道 |
| `current.bot_conversations` | `integer` | 其中「除了同仁只有 Bot」的頻道數 |
| `current.messages` | `integer` | 訊息數，含 Bot 發話 |
| `current.attention` | `integer` | 「需要注意」的對話數：主訊號落在 `attention_signals` 內的條數 |
| `current.health_rate` | `number \| null` | 健康度，0–100、一位小數。健康對話 ÷ 對外對話。沒有對外對話時是 `null` |
| `current.risk_rate` | `number \| null` | 風險率，`attention` ÷ 對外對話。沒有對外對話時是 `null` |
| `current.by_signal` | `Record<SignalCode, integer>` | 各訊號的對話數，八種訊號都有鍵。每條對話只算它的主訊號一次 |
| `current.by_review_status` | `Record<ReviewStatus, integer>` | 各處理狀態的對話數，五種狀態都有鍵 |

**回應範例 · 200（`previous` 只列部分欄位）**

```json
{
  "message": "",
  "data": {
    "enabled": true,
    "state": "ready",
    "data_from": "2026-03-09",
    "imported_through": "2026-09-03",
    "window": { "from": "2026-08-05", "to": "2026-09-03", "days": 30 },
    "current": {
      "conversations": 96,
      "external_conversations": 58,
      "internal_conversations": 38,
      "bot_conversations": 31,
      "messages": 4312,
      "attention": 21,
      "health_rate": 55.2,
      "risk_rate": 36.2,
      "by_signal": {
        "unanswered": 9, "stale": 8, "high_activity": 4, "needs_info": 5,
        "healthy": 32, "internal_collab": 38, "closed": 0, "not_tracked": 0
      },
      "by_review_status": { "open": 15, "later": 3, "followed": 2, "no_action": 1, "none": 75 }
    },
    "previous": {
      "from": "2026-07-06", "to": "2026-08-04",
      "conversations": 88, "external_conversations": 51,
      "attention": 25, "health_rate": 49.0, "risk_rate": 49.0
    },
    "diff": {
      "external_conversations": 7, "attention": -4, "messages": 332,
      "health_rate_points": 6.2, "risk_rate_points": -12.8
    },
    "thresholds": {
      "stale_days": 14, "high_activity_percentile": 90,
      "high_activity_floor": 100, "high_activity_threshold": 100,
      "attention_signals": ["unanswered", "stale", "high_activity"],
      "attention_candidates": ["unanswered", "stale", "high_activity", "needs_info"],
      "source": "system_default",
      "defaults": { "stale_days": 14, "high_activity_floor": 100,
                    "attention_signals": ["unanswered", "stale", "high_activity"] }
    }
  }
}
```

#### 前端注意

- 比率與各狀態的計數直接顯示後端的值。清單一頁只有 20 筆，自己數只數得到當頁，會隨翻頁而變。
- `health_rate`、`risk_rate` 是 `null` 時顯示「—」。「沒有對外對話」和「健康度 0%」是兩件事。
- `health_rate` 加 `risk_rate` 不一定等於 100：資料待補與未追蹤的對話兩邊都不算。
- `by_signal` 每條對話只算主訊號，所以同時「未回覆」又「很久沒動」的對話只出現在「未回覆」那一格，「很久沒動」的數字會偏低。要看全部命中的條件，讀清單每一列的 `signal.reasons`。
- `messages` 與 `internal_conversations` 含 Bot 頻道與 Bot 發話；`bot_conversations` 告訴你其中有幾條是 Bot 頻道。
- 上期用同一組門檻重算，所以「較上期」是兩個期間在同一套規則下的差。

### 3.2 對話清單

`GET` `/api/interaction/conversations`　權限 `interaction-analytics:view`

對話表格與「先確認這些對話」佇列共用這支。每條對話一列，附主訊號與處理狀態。

#### 參數

| 名稱 | 位置 | 型別 | 說明 |
| --- | --- | --- | --- |
| `from`、`to` | `query` | `string` | 區間，見[時間區間](#13-時間區間) |
| `scope` | `query` | `string` | `external` 對外／`internal` 對內 |
| `signal` | `query` | `string` | 主訊號代碼（見[字典](#5-字典)）。比對的是 `signal.code`，不是 `reasons` |
| `review_status` | `query` | `string` | `open`／`later`／`followed`／`no_action`／`none` |
| `lifecycle` | `query` | `string` | `active`／`paused`／`ended`，比對生效值 |
| `relation` | `query` | `string` | `customer`／`partner`／`supplier`／`unknown`。只比對人工分類過的，沒有「未分類」的篩選值 |
| `owner_key` | `query` | `string` | 只看某位負責人的對話，值取自列上的 `owner_key`（推定負責人） |
| `keyword` | `query` | `string` | 比對對話名稱、頻道 ID（`conversation_key`）、負責人姓名與 `owner_key`，不分大小寫 |
| `bot` | `query` | `string` | `exclude` 排除 Bot 頻道／`only` 只看 Bot 頻道／不帶＝不過濾 |
| `sort` | `query` | `string` | `messages`（預設，訊息數由多到少）／`urgent`（未回覆客戶優先，其次放最久的）／`idle`（最久沒動）／`recent`（最近有活動）／`name` |
| `per_page` | `query` | `integer` | 1–100，預設 20，超出範圍會被夾回 |
| `page` | `query` | `integer` | 頁碼，預設 1 |
| 門檻參數 | `query` | — | 見[門檻覆寫參數](#14-門檻覆寫參數) |

#### 回應

`data` 是對話列的陣列；`meta` 有 `pagination`（`current_page`、`per_page`、`total`、`last_page`）、`window`，以及本次使用的 `thresholds`（欄位同[判定門檻](#37-判定門檻)的前半段）。每一列有 42 個欄位：

| 欄位 | 型別 | 說明 |
| --- | --- | --- |
| **識別與名稱** |  |  |
| `id` | `integer` | 對話 id，所有 `{id}` 路徑用它 |
| `conversation_key` | `string` | LINE WORKS 頻道 ID |
| `name` | `string \| null` | 畫面顯示用的名稱：人工命名優先，否則是系統推定名（從參與者拼出來，會隨參與者進出而變） |
| `display_name_manual` | `string \| null` | 人工命名。改名輸入框預填它，不要預填 `name` |
| `type` | `"direct" \| "group" \| null` | 1 對 1 或群組（推定） |
| **範圍與追蹤** |  |  |
| `scope` | `"external" \| "internal"` | 對外或對內，人工值優先 |
| `is_external` | `boolean` | `scope === "external"` |
| `is_closed` | `boolean` | 封存。目前沒有寫入路徑，恆為 `false` |
| `closed_reason` | `string \| null` | 同上，恆為 `null` |
| `tracks_signals` | `boolean` | 這條對話現在有沒有在判訊號。人工暫停追蹤且之後沒有新活動時為 `false` |
| `lifecycle` | `"active" \| "paused" \| "ended"` | **生效的**追蹤狀態。暫停或結束後客戶又有動靜，會自動回到 `active` |
| `lifecycle_label` | `string` | `lifecycle` 的中文 |
| `lifecycle_stored` | `"active" \| "paused" \| "ended" \| null` | 使用者實際選的值。編輯下拉預填它 |
| `relation` | `"customer" \| "partner" \| "supplier" \| "unknown" \| null` | 人工分類的外部對象。`null` 是還沒有人分類 |
| `relation_label` | `string \| null` | `relation` 的中文 |
| `customer_id` | `integer \| null` | 對應的客戶主檔 id |
| `customer_name` | `string \| null` | 客戶名稱 |
| **負責人** |  |  |
| `owner_key` | `string \| null` | 推定負責人的鍵，例如 `email:sales@example.com`。`owner_key` 篩選與同仁負載都只認它 |
| `owner_name` | `string \| null` | 顯示用姓名：人工指定優先，其次推定 |
| `owner_employee_id_manual` | `integer \| null` | 人工指定的成員 id |
| `owner_name_inferred` | `string \| null` | 推定負責人的姓名。編輯表單用它寫「依推定：○○」 |
| `owner_account` | `string \| null` | 負責人的 email，用來分辨同名的人。外部 LINE 使用者是 `null` |
| `has_owner` | `boolean` | 有人工或推定的負責人。沒有就會得到「資料待補」 |
| `writer_count` | `integer` | 區間內發過話的同仁數，不等於 `people_count` |
| **參與者與數量** |  |  |
| `people_count` | `integer` | 參與者數，含同仁、外部人員、Bot |
| `has_internal` | `boolean` | 有同仁參與 |
| `bot_people` | `integer` | Bot 參與者數 |
| `has_bot` | `boolean` | 有 Bot 參與 |
| `is_bot_only` | `boolean` | 除了同仁只有 Bot，也就是「Bot 頻道」。標示與篩選用它，不要用 `has_bot` |
| `event_count` | `integer` | 區間內事件數。「訊息很多」比的是它 |
| `message_count` | `integer` | 區間內訊息數 |
| `internal_message_count` | `integer` | 同仁發出的訊息數 |
| `external_message_count` | `integer` | 外部人員發出的訊息數 |
| `active_days` | `integer` | 區間內有活動的天數 |
| `last_active_on` | `string` | 區間內最後有活動的日子（`Y-m-d`） |
| `days_idle` | `integer` | 距離區間結束日（`window.to`）幾天沒動，不是距離今天 |
| `last_speaker_external` | `boolean` | 區間內最後發話的是外部人員，「未回覆客戶」的判準之一 |
| **訊號與處理** |  |  |
| `signal` | `{ code, label, reasons }` | `code` 是主訊號、`label` 是中文、`reasons` 是所有命中的條件 |
| `review_status` | `ReviewStatus` | 處理狀態，由處理紀錄推導出來 |
| `review_status_label` | `string` | 處理狀態的中文 |
| `actionable_signals` | `string[]` | 可以被處理的訊號。空陣列就不顯示處理按鈕 |
| `evidence` | `string \| null` | 這條對話最後一筆事件的日期。記錄處理結果時原樣帶回，用來偵測畫面過期 |

**回應範例 · 200（只列一列）**

```json
{
  "message": "",
  "data": [
    {
      "id": 12,
      "conversation_key": "c-abc",
      "name": "大客戶 A 專案群",
      "display_name_manual": null,
      "scope": "external",
      "is_external": true,
      "type": "group",
      "is_closed": false,
      "tracks_signals": true,
      "closed_reason": null,
      "lifecycle": "active",
      "lifecycle_label": "持續追蹤",
      "lifecycle_stored": null,
      "relation": null,
      "relation_label": null,
      "customer_id": null,
      "customer_name": null,
      "evidence": "2026-09-02",
      "owner_key": "email:sales@coolbe.com.tw",
      "owner_name": "王小明",
      "owner_employee_id_manual": null,
      "owner_name_inferred": "王小明",
      "owner_account": "sales@coolbe.com.tw",
      "has_owner": true,
      "writer_count": 3,
      "has_internal": true,
      "people_count": 6,
      "bot_people": 0,
      "has_bot": false,
      "is_bot_only": false,
      "event_count": 210,
      "message_count": 198,
      "internal_message_count": 96,
      "external_message_count": 102,
      "active_days": 24,
      "last_active_on": "2026-09-02",
      "days_idle": 1,
      "last_speaker_external": true,
      "signal": { "code": "unanswered", "label": "未回覆客戶", "reasons": ["unanswered", "high_activity"] },
      "review_status": "open",
      "review_status_label": "待確認",
      "actionable_signals": ["unanswered", "high_activity"]
    }
  ],
  "meta": {
    "pagination": { "current_page": 1, "per_page": 20, "total": 58, "last_page": 3 },
    "window": { "from": "2026-08-05", "to": "2026-09-03", "days": 30 },
    "thresholds": { "stale_days": 14, "high_activity_threshold": 100, "source": "system_default" }
  }
}
```

#### 前端注意

- 只有一位參與者的頻道不會出現，「自己傳給自己」不算對話。
- 訊號是查詢時算的，「訊息很多」的門檻看整批外部對話的分佈。同一條對話在不同日期區間可能是不同的訊號，這是正確的。
- 分頁在後端記憶體裡做，每一頁用同一個門檻，所以訊號不會因為翻頁而改變。頁碼超過最後一頁回 200 與空陣列，`current_page` 照你要的頁碼回報。
- 篩選值不驗證：不認得的值回空清單，不是 422。`sort` 不認得就用預設排序。
- `bot` 預設不過濾。Bot 頻道很多（測試租戶實測約 85%），畫面預設建議帶 `bot=exclude`。判準是 `is_bot_only`：真人服務的對話是「客戶＋Bot、沒有同仁」，不會被排除。
- 「先確認這些對話」佇列：`sort=urgent&review_status=open`。
- 未開通時回 `{ "message": "", "data": [] }`，沒有 `meta`。

### 3.3 對話明細

`GET` `/api/interaction/conversations/{id}`　權限 `interaction-analytics:view`

明細頁與編輯表單用。回參與者、逐日計數，以及表單預填需要的人工值與推定值。

#### 參數

| 名稱 | 位置 | 型別 | 說明 |
| --- | --- | --- | --- |
| `id` | `path` | `integer` | 對話 id，取自清單的 `id` |
| `from`、`to` | `query` | `string` | 區間，影響 `daily` 與訊號 |
| 門檻參數 | `query` | — | 見[門檻覆寫參數](#14-門檻覆寫參數) |

#### 回應 data

| 欄位 | 型別 | 說明 |
| --- | --- | --- |
| **識別與時間** |  |  |
| `id`、`conversation_key` | `integer`、`string` | 同清單 |
| `name` | `string \| null` | 畫面顯示用的名稱（人工命名優先） |
| `scope` | `"external" \| "internal"` | 生效的範圍 |
| `type` | `"direct" \| "group" \| null` | 1 對 1 或群組（推定） |
| `is_closed`、`closed_reason` | `boolean`、`string \| null` | 目前恆為 `false`、`null` |
| `first_event_at` | `string \| null` | 這條對話第一筆事件的時刻（UTC ISO 8601），不受區間限制 |
| `last_event_at` | `string \| null` | 最後一筆事件的時刻（UTC ISO 8601），不受區間限制 |
| **訊號與處理（對話在區間內沒有活動時，`signal` 與 `review_status`、`review_status_label` 是 `null`，`actionable_signals` 是 `[]`）** |  |  |
| `signal` | `{ code, label, reasons } \| null` | 同清單 |
| `review_status`、`review_status_label` | `ReviewStatus \| null`、`string \| null` | 同清單 |
| `actionable_signals` | `string[]` | 同清單。直接用網址開明細時手上沒有清單那一列，所以明細也帶這兩欄 |
| `evidence` | `string \| null` | 記錄處理結果時原樣帶回 |
| **編輯表單：人工值與推定值分開給** |  |  |
| `display_name_manual` | `string \| null` | 人工命名（預填） |
| `display_name_inferred` | `string \| null` | 系統推定名（提示） |
| `scope_manual` | `"external" \| "internal" \| null` | 人工指定的範圍（預填） |
| `scope_inferred` | `"external" \| "internal" \| null` | 推定的範圍（提示） |
| `relation` | `RelationCode \| null` | 人工分類的外部對象（預填） |
| `relation_suggested` | `"supplier" \| "customer" \| null` | 依外部參與者身分給的建議。只是建議，沒有人分類過 `relation` 仍是 `null`；`partner` 沒有推定來源，不會出現 |
| `lifecycle` | `"active" \| "paused" \| "ended"` | 生效的追蹤狀態 |
| `lifecycle_stored` | `"active" \| "paused" \| "ended" \| null` | 使用者選的值（預填） |
| `customer_id`、`customer_name` | `integer \| null`、`string \| null` | 對應的客戶（`customer_name` 預填） |
| `owner_employee_id_manual` | `integer \| null` | 人工指定的負責人 id（預填） |
| `owner_name` | `string \| null` | 顯示用的負責人姓名（人工優先） |
| `owner_name_inferred` | `string \| null` | 推定負責人的姓名（提示） |
| `owner_key` | `string \| null` | 推定負責人的鍵，可在 `participants[].participant_key` 找到對應的人，下拉才選得中推定的那位 |
| **參與者與逐日** |  |  |
| `participants[]` | `array` | 依 `message_count` 由多到少排序，欄位見下表 |
| `daily[]` | `array` | 區間內每天的計數，欄位見下表。只有有活動的日子，沒有補 0 |

#### `participants[]` 與 `daily[]`

| 欄位 | 型別 | 說明 |
| --- | --- | --- |
| **`participants[]`** |  |  |
| `participant_key` | `string` | 穩定的身分鍵：`email:…`、`line:<uuid>`（外部 LINE 使用者）、`bot:…` |
| `name` | `string \| null` | 顯示名稱，是匯入當時稽核記錄上的字樣，沒有新活動的對話不會更新，所以同仁改名後這裡可能還是舊名（負責人的 `owner_name` 才以成員資料為準） |
| `is_internal` | `boolean` | 是否為同仁 |
| `class` | `string` | `internal` 同仁／`customer` 外部人員／`vendor` 外部但不是客戶（例如 LINE WORKS 原廠）／`bot`／`unknown` |
| `employee_id` | `integer \| null` | 對應的成員 id。同仁才有，可當負責人候選 |
| `first_seen_at`、`last_seen_at` | `string` | `Y-m-d` |
| `message_count` | `integer` | **全期間累計**，不是這個區間的。回答「這個人在這條對話有多活躍」 |
| **`daily[]`** |  |  |
| `date` | `string` | 租戶業務時區的日期 |
| `messages`、`internal_messages`、`external_messages` | `integer` | 當天的訊息數、同仁發的、外部人員發的 |
| `events`、`participants` | `integer` | 當天的事件數、有活動的參與者數 |

**回應範例 · 200**

```json
{
  "message": "",
  "data": {
    "id": 12,
    "conversation_key": "c-abc",
    "name": "大客戶 A 專案群",
    "scope": "external",
    "type": "group",
    "is_closed": false,
    "closed_reason": null,
    "first_event_at": "2026-04-02T01:12:00.000000Z",
    "last_event_at": "2026-09-02T09:40:00.000000Z",
    "signal": { "code": "unanswered", "label": "未回覆客戶", "reasons": ["unanswered"] },
    "review_status": "open",
    "review_status_label": "待確認",
    "actionable_signals": ["unanswered"],
    "evidence": "2026-09-02",
    "display_name_manual": null,
    "display_name_inferred": "吳先生、王小明 等 6 人",
    "scope_manual": null,
    "scope_inferred": "external",
    "relation": null,
    "relation_suggested": "customer",
    "lifecycle": "active",
    "lifecycle_stored": null,
    "customer_id": null,
    "customer_name": null,
    "owner_employee_id_manual": null,
    "owner_name": "王小明",
    "owner_name_inferred": "王小明",
    "owner_key": "email:sales@coolbe.com.tw",
    "participants": [
      { "participant_key": "email:sales@coolbe.com.tw", "name": "王小明", "is_internal": true,
        "class": "internal", "employee_id": 31,
        "first_seen_at": "2026-04-02", "last_seen_at": "2026-09-02", "message_count": 96 }
    ],
    "daily": [
      { "date": "2026-09-02", "messages": 14, "internal_messages": 6,
        "external_messages": 8, "events": 14, "participants": 3 }
    ]
  }
}
```

#### 前端注意

- 明細沒有 `relation_label`、`lifecycle_label`、`owner_account`，也沒有 `message_count` 等區間計數。標籤用[字典](#5-字典)對照；計數用清單那一列，或加總 `daily`。
- `daily` 沒有補 0，只有有活動的日子。畫圖要自己補，或改用 `trend`。
- 編輯表單預填人工值，推定值只當提示。直接預填推定值的話，使用者按儲存就會把它固定住，之後它不再隨資料更新。
- 對話不存在或屬於別的租戶，一律 404「對話不存在」。

### 3.4 處理紀錄

`GET` `/api/interaction/conversations/{id}/decisions`　權限 `interaction-analytics:view`

明細頁的「處理紀錄」。新到舊，最多 50 筆。

#### 參數

| 名稱 | 位置 | 型別 | 說明 |
| --- | --- | --- | --- |
| `id` | `path` | `integer` | 對話 id |

#### 回應 data（陣列，每筆）

| 欄位 | 型別 | 說明 |
| --- | --- | --- |
| `status`、`status_label` | `string` | 這一筆的處理結果：`followed`／`no_action`／`later`／`open`，與中文 |
| `signal_code`、`signal_label` | `string` | 這一筆記在哪個訊號上 |
| `evidence` | `string \| null` | 當時這條對話最後有動靜的日期 |
| `note` | `string \| null` | 備註 |
| `until` | `string \| null` | `later` 的下次確認時間（UTC ISO 8601） |
| `decided_at` | `string` | 記錄時間（UTC ISO 8601） |
| `decided_by` | `string \| null` | 操作者的 email。帳號已被刪除時是 `null` |

**回應範例 · 200**

```json
{
  "message": "",
  "data": [
    {
      "status": "followed", "status_label": "已跟進",
      "signal_code": "unanswered", "signal_label": "未回覆客戶",
      "evidence": "2026-09-03", "note": "已約好下週討論",
      "until": null,
      "decided_at": "2026-09-08T02:00:00.000000Z",
      "decided_by": "a@example.com"
    }
  ]
}
```

#### 前端注意

- 不按 `evidence` 過濾：「上週已跟進、這週客戶又來了」會看到兩筆，這正是紀錄的用途。
- 一次處理會對每個可處理訊號各寫一筆，所以同一個 `decided_at` 可能有好幾列。
- 紀錄只增不改。「重新列為待確認」也是新增一筆 `open`。
- `decided_by` 是 `null` 時顯示「帳號已刪除」之類的說明，不要顯示成「系統」。
- 沒有紀錄回 `[]`；對話不存在 404。

### 3.5 同仁負載

`GET` `/api/interaction/staff-load`　權限 `interaction-analytics:view`

同仁負載表。一位同仁一列，沒有分頁。

#### 參數

| 名稱 | 位置 | 型別 | 說明 |
| --- | --- | --- | --- |
| `from`、`to` | `query` | `string` | 區間，見[時間區間](#13-時間區間) |
| 門檻參數 | `query` | — | 這張表的數字只用到 `stale_days`，建議整個畫面仍帶同一組，見[門檻覆寫參數](#14-門檻覆寫參數) |

#### 回應

`data` 是同仁的陣列；`meta.window` 是實際區間，`meta.stale_days` 是本次使用的值。

| 欄位 | 型別 | 說明 |
| --- | --- | --- |
| **身分** |  |  |
| `owner_key` | `string` | 同仁的鍵，可拿去當清單的 `owner_key` 篩選 |
| `name` | `string` | 姓名，以成員資料為準 |
| `account` | `string \| null` | email |
| `employee_id` | `integer \| null` | 成員 id |
| **以推定負責人為主體** |  |  |
| `conversations` | `integer` | 他是推定負責人的外部對話數 |
| `active` | `integer` | 其中 `days_idle` 小於 `stale_days` 的條數 |
| `risks` | `integer` | 其中主訊號是「未回覆客戶」或「很久沒動」的條數，不含「訊息很多」 |
| `messages` | `integer` | 這些對話的訊息總量，含客戶與其他同仁發的 |
| **他自己送出的** |  |  |
| `messages_sent` | `integer` | 他自己送出的訊息數 |
| `conversations_spoken` | `integer` | 他發過話的對話數 |
| `active_days` | `integer` | 他發話的天數 |

**回應範例 · 200**

```json
{
  "message": "",
  "data": [
    {
      "owner_key": "email:sales@coolbe.com.tw", "name": "王小明",
      "account": "sales@coolbe.com.tw", "employee_id": 31,
      "conversations": 12, "active": 9, "risks": 3, "messages": 842,
      "messages_sent": 317, "conversations_spoken": 14, "active_days": 21
    }
  ],
  "meta": { "window": { "from": "2026-08-05", "to": "2026-09-03", "days": 30 }, "stale_days": 14 }
}
```

#### 前端注意

- **排序是風險優先**：`risks`、`conversations`、`messages_sent` 由多到少，最後依姓名。請維持後端的順序，不要改成依訊息量排序。這張表回答「誰需要幫忙」，不是排行榜。
- 畫面建議保留一句說明：「顯示期間內的互動量與涵蓋範圍，不代表業績或績效」。
- 兩組數字意思不同。`messages` 是他負責的對話總量；`messages_sent` 才是他自己發的。拿 `messages` 當「他發了幾則」，會出現「從沒發話的人訊息量 842」。
- 有發話但不是任何對話推定負責人的同仁也會列出，這時 `conversations` 是 0。
- 負責人只依**推定**值歸戶。在對話上人工指定負責人，只改清單與明細的顯示，不會移動這張表的歸屬。
- 未開通時回 `{ "message": "", "data": [] }`，沒有 `meta`。

### 3.6 逐日趨勢

`GET` `/api/interaction/trend`　權限 `interaction-analytics:view`

逐日趨勢圖。區間內每一天一列，沒有活動的日子補 0。

#### 參數

| 名稱 | 位置 | 型別 | 說明 |
| --- | --- | --- | --- |
| `from`、`to` | `query` | `string` | 區間，見[時間區間](#13-時間區間)。這支不吃門檻參數，因為它只回原始計數 |

#### 回應 data（陣列，每天一列）

| 欄位 | 型別 | 說明 |
| --- | --- | --- |
| `date` | `string` | 租戶業務時區的日期 |
| `messages` | `integer` | 當天訊息數 |
| `internal_messages` | `integer` | 同仁發出的 |
| `external_messages` | `integer` | 外部人員發出的 |
| `active_conversations` | `integer` | 當天有活動的對話數 |

**回應範例 · 200（只列一天）**

```json
{
  "message": "",
  "data": [
    { "date": "2026-09-02", "messages": 148, "internal_messages": 71,
      "external_messages": 77, "active_conversations": 19 }
  ]
}
```

#### 前端注意

- 沒有活動的日子補 0，折線圖不用再補。跳過的話，兩週的空白會被畫成一條直線，看起來像一直很平穩。
- 這是原始計數，含只有一位參與者的頻道與 Bot 發話，所以逐日加總不一定等於總覽的 `messages`。兩個數字不要並排當成同一個口徑。
- `internal_messages` 加 `external_messages` 可能小於 `messages`，差額是 Bot 發的訊息。
- 未開通時回 `{ "message": "", "data": [] }`。

### 3.7 判定門檻

`GET` `/api/interaction/thresholds`　權限 `interaction-analytics:view`

門檻設定面板用。回目前生效的門檻、可選的值域、各訊號的中文標籤，以及外部對話事件量的分佈。使用者看得到判準，比能改判準更重要。

#### 參數

| 名稱 | 位置 | 型別 | 說明 |
| --- | --- | --- | --- |
| `from`、`to` | `query` | `string` | 區間，影響 `high_activity_threshold` 與 `distribution` |
| 門檻參數 | `query` | — | 見[門檻覆寫參數](#14-門檻覆寫參數) |

#### 回應 data

| 欄位 | 型別 | 說明 |
| --- | --- | --- |
| `stale_days` | `integer` | 本次使用的「很久沒動」天數 |
| `high_activity_percentile` | `integer` | 固定 90，不能調 |
| `high_activity_floor` | `integer` | 本次使用的「訊息很多」下限 |
| `high_activity_threshold` | `integer` | 實際生效的門檻，`max(下限, P90)`。對話的 `event_count` 大於等於它就是「訊息很多」 |
| `attention_signals` | `string[]` | 目前計入「需要注意」的訊號 |
| `attention_candidates` | `string[]` | 可以勾選的值域。勾選框的選項取這個，不要自己列 |
| `source` | `"system_default" \| "override"` | `override` 時畫面要標「已調整」 |
| `defaults` | `object` | 系統預設：`stale_days`、`high_activity_floor`、`attention_signals`。「還原預設」用 |
| `signals` | `Record<SignalCode, string>` | 八種訊號代碼對中文標籤，訊號標籤的字典 |
| `distribution` | `{ n, min, median, p90, max }` | 這個區間外部對話事件量的分佈。`n` 是 0 時其餘為 `null` |

**回應範例 · 200**

```json
{
  "message": "",
  "data": {
    "stale_days": 14,
    "high_activity_percentile": 90,
    "high_activity_floor": 100,
    "high_activity_threshold": 100,
    "attention_signals": ["unanswered", "stale", "high_activity"],
    "attention_candidates": ["unanswered", "stale", "high_activity", "needs_info"],
    "source": "system_default",
    "defaults": { "stale_days": 14, "high_activity_floor": 100,
                  "attention_signals": ["unanswered", "stale", "high_activity"] },
    "signals": {
      "unanswered": "未回覆客戶", "stale": "很久沒動", "high_activity": "訊息很多",
      "needs_info": "資料待補", "healthy": "健康", "internal_collab": "內部協作",
      "closed": "已封存", "not_tracked": "未追蹤"
    },
    "distribution": { "n": 58, "min": 1, "median": 10, "p90": 99, "max": 221 }
  }
}
```

#### 前端注意

- 「訊息很多」的實際門檻不是固定的 100：區間短時常被下限 100 壓著，區間長時由 P90 決定。面板要顯示 `high_activity_threshold`，並用 `distribution` 讓使用者判斷下限合不合用。
- 「訊息很多」比的是 `event_count`，不是 `message_count`。
- 未開通時只回 `{ "enabled": false, … }` 那一組四個欄位。

## 4. 寫入端點

*3 支，需要 `interaction-analytics:edit`。都會自動記入後台操作歷程，前端不用另外呼叫*

### 4.1 對話命名

`PATCH` `/api/interaction/conversations/{id}/name`　權限 `interaction-analytics:edit`

人工命名一條對話。只寫人工欄位，系統推定的名稱不動。

#### 參數

| 名稱 | 位置 | 型別 | 說明 |
| --- | --- | --- | --- |
| `id` | `path` | `integer` | 對話 id |
| `name`（必須出現） | `body` | `string \| null` | 最長 191 字。`null`、空字串、只有空白＝清除人工命名，回到推定名 |

#### 回應 data

| 欄位 | 型別 | 說明 |
| --- | --- | --- |
| `id` | `integer` | 對話 id |
| `name` | `string \| null` | 畫面該顯示的名稱，不用自己再判斷人工值或推定值 |
| `display_name_manual` | `string \| null` | 人工命名 |
| `display_name_inferred` | `string \| null` | 系統推定名 |

**請求 body**

```json
{ "name": "宏遠工業 · 報價" }
```

**回應範例 · 200**

```json
{
  "message": "已更新對話名稱",
  "data": {
    "id": 12,
    "name": "宏遠工業 · 報價",
    "display_name_manual": "宏遠工業 · 報價",
    "display_name_inferred": "吳先生、王小明 等 4 人"
  }
}
```

#### 前端注意

- `name` 這個鍵一定要在 body 裡，值可以是 `null`。整個省略會是 422。
- 清除人工命名不需要另一支還原端點，送 `null` 就好。
- 推定名會隨參與者進出而變，命名過的對話名稱則固定，不會被每日匯入改動。
- `PATCH …/data` 也能改名，兩支寫的是同一欄。
- 錯誤：對話不存在 404；超過 191 字 422。

### 4.2 對話資料

`PATCH` `/api/interaction/conversations/{id}/data`　權限 `interaction-analytics:edit`

整份表單一次存：名稱、範圍、外部對象、追蹤狀態、客戶公司、負責人。只寫人工欄位，系統推定的一律不動。

#### 參數

| 名稱 | 位置 | 型別 | 說明 |
| --- | --- | --- | --- |
| `id` | `path` | `integer` | 對話 id |
| `name`（必須出現） | `body` | `string \| null` | 人工命名，最長 191 字。`null`＝回到推定名 |
| `scope`（必須出現） | `body` | `"external" \| "internal" \| null` | 對外或對內。`null`＝回到推定值 |
| `relation`（必須出現） | `body` | `"customer" \| "partner" \| "supplier" \| "unknown" \| null` | 外部對象。`null`＝清除分類。不會關掉訊號 |
| `lifecycle`（必須出現） | `body` | `"active" \| "paused" \| "ended" \| null` | 追蹤狀態。`paused`、`ended` 會關掉這條對話的訊號 |
| `customer_name`（必須出現） | `body` | `string \| null` | 客戶公司名稱，打字輸入，最長 191 字。`null`＝清除對應 |
| `owner_employee_id`（必須出現） | `body` | `integer \| null` | 人工指定的負責人，成員 `id`，必須屬於同一租戶，否則 422。`null`＝回到推定負責人 |

#### 回應 data

| 欄位 | 型別 | 說明 |
| --- | --- | --- |
| `id`、`name`、`scope` | — | 對話 id、畫面顯示用的名稱、生效的範圍 |
| `relation`、`relation_label` | `string \| null` | 外部對象與中文，未分類時都是 `null` |
| `lifecycle` | `string` | 生效的追蹤狀態 |
| `lifecycle_stored` | `string \| null` | 使用者選的值 |
| `lifecycle_label` | `string` | 生效值的中文 |
| `customer_id`、`customer_name` | `integer \| null`、`string \| null` | 對應的客戶。輸入框用 `customer_name` 預填 |
| `owner_employee_id_manual` | `integer \| null` | 人工指定的負責人 id |

**請求 body（六個欄位都要有）**

```json
{
  "name": "宏遠工業 · 報價",
  "scope": "external",
  "relation": "customer",
  "lifecycle": null,
  "customer_name": "聖僑資訊",
  "owner_employee_id": 31
}
```

**還原推定資料：六個欄位全送 null**

```json
{ "name": null, "scope": null, "relation": null, "lifecycle": null, "customer_name": null, "owner_employee_id": null }
```

**回應範例 · 200**

```json
{
  "message": "已更新對話資料",
  "data": {
    "id": 12,
    "name": "宏遠工業 · 報價",
    "scope": "external",
    "relation": "customer",
    "relation_label": "客戶",
    "lifecycle": "active",
    "lifecycle_stored": null,
    "lifecycle_label": "持續追蹤",
    "customer_id": 4,
    "customer_name": "聖僑資訊",
    "owner_employee_id_manual": 31
  }
}
```

#### 前端注意

- **六個鍵都要帶**，少一個回 422。這是整份表單送出：使用者清空的格子送 `null`，後端才知道要清掉。省略的欄位不會被當成「不要動」。
- `lifecycle` 設成 `paused` 或 `ended` 會關掉這條對話的訊號，但只對設定當時看到的活動有效，之後又有新訊息就自動回到 `active`。回應同時給生效值 `lifecycle` 與使用者選的 `lifecycle_stored`，畫面顯示前者、下拉預填後者。
- `relation` 只是分類，不會關掉訊號。
- `customer_name` 是打字輸入。同一個字串（租戶內不分大小寫，前後空白會去掉）會對應到同一個客戶；「聖僑」與「聖僑資訊」會是兩個客戶。目前沒有客戶清單端點。
- `owner_employee_id` 是成員的 `id`，不是姓名，也不是 LINE WORKS 的 user id。候選可以用明細 `participants[].employee_id` 不是 `null` 的同仁，或既有的成員挑選器，例如 `GET /api/departments/member-options`（回 `id`、`name`、`email`，需要 `departments:view` 權限）。
- 這支不要求對話在區間內有活動，也不需要 `evidence`。
- 錯誤：對話不存在 404；欄位不合 422，`errors` 的鍵是欄位名稱。

### 4.3 記錄處理結果

`POST` `/api/interaction/conversations/{id}/decisions`　權限 `interaction-analytics:edit`

對這條對話目前命中的每個可處理訊號（未回覆客戶、很久沒動、訊息很多）各記一筆處理結果。

#### 參數

| 名稱 | 位置 | 型別 | 說明 |
| --- | --- | --- | --- |
| `id` | `path` | `integer` | 對話 id |
| `from`、`to`、門檻參數 | `query` | — | 帶畫面正在用的那一組。後端用它們算出這條對話命中哪些訊號；不帶就用預設的 30 天，記錄的訊號可能與使用者看到的不一致 |
| `status`（必填） | `body` | `string` | `followed` 已跟進／`no_action` 不需處理／`later` 稍後確認／`open` 重新列為待確認 |
| `note` | `body` | `string \| null` | 備註，最長 1000 字 |
| `until` | `body` | `string \| null` | `status` 是 `later` 時必填，ISO 8601 時間（例如 `2026-09-15T09:00:00Z`），要晚於現在 |
| `evidence`（必須出現） | `body` | `string \| null` | 清單或明細回的 `evidence` 原值（`Y-m-d`）。對話還沒有任何事件時是 `null`，鍵仍要送 |

#### 回應 data

| 欄位 | 型別 | 說明 |
| --- | --- | --- |
| `review_status` | `ReviewStatus \| null` | 重算後的處理狀態，直接更新那一列，不用自己推導 |
| `review_status_label` | `string \| null` | 中文 |
| `recorded` | `string[]` | 這次寫入了哪些訊號。空陣列表示沒有可處理的訊號（例如這個區間內這條對話沒有活動），沒有寫入任何東西 |

**請求 body**

```json
{
  "status": "followed",
  "note": "已約好下週討論",
  "evidence": "2026-09-02"
}
```

**稍後確認：until 必填**

```json
{
  "status": "later",
  "until": "2026-09-15T09:00:00Z",
  "evidence": "2026-09-02"
}
```

**回應範例 · 200**

```json
{
  "message": "已記錄處理結果",
  "data": {
    "review_status": "followed",
    "review_status_label": "已跟進",
    "recorded": ["unanswered", "high_activity"]
  }
}
```

**409：畫面過期**

```json
{ "message": "這條對話在你看畫面之後又有新活動，請重新整理再處理", "data": null }
```

#### 前端注意

- **`evidence` 是樂觀鎖**。每日匯入會推進「最後有動靜的那一天」，不比對的話，使用者沒看過的新活動會被直接標成已處理。與伺服器現況不同回 409：提示使用者並重新載入，不要自動重送。
- 處理狀態是推導出來的，不存在對話上。客戶又有動靜（`evidence` 變了）就是新的一組，訊號自動回到待確認，不需要任何復活動作。
- `status` 是 `later` 時 `until` 必填且要晚於現在，否則 422。到期由讀取時判斷，到期後那條對話自動回到待確認，不靠排程。
- `open` 是「重新列為待確認」，同樣新增一筆，不會刪掉舊紀錄。紀錄只增不改，沒有刪除端點。
- 處理按鈕只看 `actionable_signals` 是否為空，並且使用者要有 `edit` 權限。不要自己列哪些訊號可處理。
- **「資料待補」不能處理**。它要的是補負責人或客戶公司，不是跟進。按「已跟進」不會讓資料變完整，只會讓缺資料的對話從佇列消失。這種列的按鈕改導到編輯表單。
- 「訊息很多」自 2026-09-08 起可以處理，因為訊息突然變多可能是客訴正在燒，至少要有人看一眼。
- 錯誤：對話不存在 404；`evidence` 過期 409；`status` 不合法、`later` 沒帶 `until` 或 `until` 已過期 422。

## 5. 字典

*目前沒有端點回傳這些選項（訊號標籤除外，見 `thresholds.signals`），請照下表寫在前端*

### 5.1 訊號

| 代碼 | 標籤 | 判定條件 | 可處理 | 預設計入需要注意 |
| --- | --- | --- | --- | --- |
| `unanswered` | 未回覆客戶 | 有同仁參與，且區間內最後發話的是外部人員。球在我方手上，不是「客戶還沒回」 | 是 | 是 |
| `stale` | 很久沒動 | `days_idle` ≥ `stale_days`（預設 14） | 是 | 是 |
| `high_activity` | 訊息很多 | `event_count` ≥ `high_activity_threshold` | 是 | 是 |
| `needs_info` | 資料待補 | 沒有負責人（人工與推定都沒有） | 否，要去補資料 | 否，可勾選 |
| `healthy` | 健康 | 對外對話，以上都沒命中 | — | 不可選 |
| `internal_collab` | 內部協作 | 範圍是對內，不判訊號 | — | 不可選 |
| `closed` | 已封存 | 封存。目前沒有寫入路徑，不會出現 | — | 不可選 |
| `not_tracked` | 未追蹤 | 人工設了「暫停追蹤」或「已結束」，且之後沒有新活動 | — | 不可選 |

#### 主訊號怎麼挑

後端依下列順序判斷，前面命中就停。這個順序有意義，所以編號：

1. 已封存 → `closed`。
2. 範圍是對內 → `internal_collab`，不再判其他條件。
3. 追蹤狀態生效值不是 `active` → `not_tracked`。
4. 收集所有命中的條件放進 `reasons`（未回覆客戶、很久沒動、訊息很多、資料待補）。
5. 主訊號取優先序最高的一個：未回覆客戶 > 很久沒動 > 訊息很多 > 資料待補；都沒有就是 `healthy`。

### 5.2 處理狀態

| 代碼 | 標籤 | 什麼時候 | 可送出 |
| --- | --- | --- | --- |
| `open` | 待確認 | 有可處理的訊號，且任一個還沒被決定，或「稍後確認」已到期 | 是（重新列為待確認） |
| `later` | 稍後確認 | 沒有 `open`，且至少一個是還沒到期的「稍後確認」 | 是，要帶 `until` |
| `followed` | 已跟進 | 其餘情況（沒有 `open`、`later`，且不是全部 `no_action`） | 是 |
| `no_action` | 不需處理 | 所有可處理訊號都是「不需處理」 | 是 |
| `none` | 沒有待確認事項 | 這條對話沒有可處理的訊號 | 否，只是推導結果 |

### 5.3 其他值域

| 欄位 | 值與中文 |
| --- | --- |
| `scope` | `external` 對外／`internal` 對內 |
| `relation` | `customer` 客戶／`partner` 合作夥伴／`supplier` 供應商／`unknown` 尚未分類 |
| `lifecycle` | `active` 持續追蹤／`paused` 暫停追蹤／`ended` 已結束 |
| `type` | `direct` 1 對 1／`group` 群組 |
| `participants[].class` | `internal` 同仁／`customer` 外部人員／`vendor` 廠商（外部但不是客戶）／`bot` Bot／`unknown` |

### 5.4 TypeScript 版本

上面幾張表整理成可以直接貼的常數。可處理的訊號不在裡面，請讀每一列的 `actionable_signals`。

**interaction-dictionary.ts**

```ts
export const SIGNAL_LABELS = {
  unanswered: '未回覆客戶',
  stale: '很久沒動',
  high_activity: '訊息很多',
  needs_info: '資料待補',
  healthy: '健康',
  internal_collab: '內部協作',
  closed: '已封存',
  not_tracked: '未追蹤',
} as const;
export type SignalCode = keyof typeof SIGNAL_LABELS;

export const REVIEW_LABELS = {
  open: '待確認',
  later: '稍後確認',
  followed: '已跟進',
  no_action: '不需處理',
  none: '沒有待確認事項',
} as const;
export type ReviewStatus = keyof typeof REVIEW_LABELS;
/** POST decisions 的 status 可送的值，none 只是推導結果 */
export type DecidableStatus = Exclude<ReviewStatus, 'none'>;

export const SCOPE_LABELS = { external: '對外', internal: '對內' } as const;
export const RELATION_LABELS = {
  customer: '客戶',
  partner: '合作夥伴',
  supplier: '供應商',
  unknown: '尚未分類',
} as const;
export const LIFECYCLE_LABELS = {
  active: '持續追蹤',
  paused: '暫停追蹤',
  ended: '已結束',
} as const;
```

## 6. 常見流程

*四個畫面會走的步驟，順序有意義*

### 6.1 開啟頁面

1. 先呼叫 `GET /overview`。`data.enabled` 是 `false` 就顯示「尚未開通」並停在這裡。
2. `data.state` 不是 `ready` 時加一條提示列，並顯示 `data_from` 到 `imported_through` 的資料範圍。
3. 日期選擇器的預設值取 `data.window`；門檻面板的預設值取 `data.thresholds`，`source` 是 `override` 時標「已調整」。
4. 同時呼叫 `GET /conversations`、`GET /staff-load`、`GET /trend`。前兩支帶同一組 `from`、`to`、門檻參數；`trend` 只帶 `from`、`to`。
5. 「先確認這些對話」佇列用 `conversations?sort=urgent&review_status=open`，Bot 頻道多時再加 `bot=exclude`。

### 6.2 處理一條對話

1. 清單那一列的 `actionable_signals` 是空陣列就不顯示處理按鈕；有值且使用者有 `edit` 權限才顯示。
2. 使用者選結果。選「稍後確認」時再讓他選下次確認的時間。
3. `POST /conversations/{id}/decisions`：body 帶 `status`、`note`、`until`、`evidence`（用那一列的 `evidence` 原值），query 帶畫面正在用的 `from`、`to`、門檻。
4. 200：用回應的 `review_status` 更新那一列，佇列依它重新篩。
5. 409：告訴使用者「這條對話在你看畫面之後又有新活動」，重新載入那一列或整份清單，由他再決定。不要自動重送。
6. 明細頁的處理紀錄用 `GET /conversations/{id}/decisions`，處理成功後重讀一次。

### 6.3 編輯對話資料

1. `GET /conversations/{id}` 取表單預設值。預填人工值：`display_name_manual`、`scope_manual`、`relation`、`lifecycle_stored`、`customer_name`、`owner_employee_id_manual`。推定值（`display_name_inferred`、`scope_inferred`、`relation_suggested`、`owner_name_inferred`）放在欄位旁當提示。
2. 送出時 `PATCH /conversations/{id}/data`，六個欄位全部帶上，使用者清空的欄位送 `null`。
3. 用回應更新畫面：`name`、`lifecycle`（生效值）、`lifecycle_stored`、`customer_name`。
4. 「還原推定資料」按鈕送六個 `null`。
5. 只想改名稱時可以用 `PATCH /conversations/{id}/name`。

### 6.4 調整門檻

1. 面板放三個控制項：天數輸入（`stale_days`）、下限輸入（`high_activity_floor`）、勾選框（`attention_signals`，選項取 `attention_candidates`）。
2. 使用者調整後，之後每一個請求都帶同一組值。「還原預設」就是把這些參數拿掉，預設值在 `thresholds.defaults`。
3. 回應的 `source` 是 `override` 時標「已調整」，讓看畫面的人知道這組數字不是系統預設。
4. 用 `distribution` 讓使用者判斷下限合不合用。

## 7. 串接檢查

*上線前逐項確認*

- [ ] 日期選擇器的預設值取回應的 `window`，今天不可選。　→ [時間區間](#13-時間區間)
- [ ] 同一個畫面的請求帶同一組 `from`／`to`／門檻參數（`trend` 與處理紀錄除外）。　→ [門檻參數](#14-門檻覆寫參數)
- [ ] 送出前檢查 `from`、`to` 是 `Y-m-d` 且 `from` 不晚於 `to`，後端不會幫你擋。　→ [時間區間](#13-時間區間)
- [ ] 處理「未開通」的三種回應形狀；`state` 不是 `ready` 時顯示提示。　→ [未開通](#15-未開通與回補中)
- [ ] `health_rate`、`risk_rate` 是 `null` 時顯示「—」，不是 0%。　→ [總覽](#31-總覽)
- [ ] 比率、訊號、各處理狀態的計數直接顯示後端的值，不在前端重算。　→ [總覽](#31-總覽)
- [ ] 清單的 `signal.label`、`review_status_label` 直接顯示；其他標籤從字典取。　→ [字典](#5-字典)
- [ ] 處理按鈕只看 `actionable_signals` 是否為空，並且使用者有 `edit` 權限。　→ [處理結果](#43-記錄處理結果)
- [ ] 處理結果帶該列的 `evidence` 原值（含 `null`），並處理 409。　→ [處理結果](#43-記錄處理結果)
- [ ] 「稍後確認」一定送 `until`，且晚於現在。　→ [處理結果](#43-記錄處理結果)
- [ ] 編輯表單預填人工值，推定值只當提示；`PATCH …/data` 六個欄位都送。　→ [對話資料](#42-對話資料)
- [ ] `lifecycle` 顯示生效值，下拉預填 `lifecycle_stored`。　→ [對話資料](#42-對話資料)
- [ ] 同仁負載維持後端的排序，並保留「不代表業績或績效」的說明。　→ [同仁負載](#35-同仁負載)
- [ ] 趨勢圖與總覽的訊息數不並排比較，兩者口徑不同。　→ [逐日趨勢](#36-逐日趨勢)
- [ ] 門檻面板顯示 `source`，`override` 時標「已調整」。　→ [判定門檻](#37-判定門檻)

## 8. 目前沒有的

*畫面設計時先避開，或另外跟後端討論*

- **沒有選項端點**。外部對象、追蹤狀態、處理狀態的選項請用上面的字典。訊號標籤可以從 `thresholds.signals` 取得。
- **沒有客戶清單與合併端點**。`customer_name` 靠輸入，相近的寫法會成為不同的客戶。
- **沒有匯出**。選單預留了 `download` 權限，還沒有端點。
- **沒有封存**。`is_closed` 恆為 `false`，要停止追蹤用 `lifecycle`。
- **沒有開通端點**。開通與回補由後端用指令 `interaction:enable`、`interaction:backfill` 執行。
- **同仁負載只依推定負責人歸戶**。人工指定的負責人只影響清單與明細的顯示（`owner_name`、`has_owner`）。如果產品希望它也算進同仁負載，需要後端調整。
- **資料每日匯入，不是即時**。今天的互動要等匯入後才看得到。
- **不驗證的輸入**。`from`／`to` 格式錯誤是 500；清單的篩選值不認得時回空清單，不是 422。
- **OpenAPI 範例少欄位**。見頁首的提醒，欄位以本文為準。

本文依後端目前的程式整理（2026-10-06）。實際回應與本文不符時，以回應為準，並請通知後端更新。
