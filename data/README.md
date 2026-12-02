# 题库数据与更新流程

这里放题库“母本”和生成题库时用到的映射表。App 运行时**不会**读取这些文件，它们只在
`scripts/build-bank.mjs` 生成 `www/app-a.html` / `www/app-b.html` 的内嵌数组时使用。

```
data/
├─ question-bank.json     源题库（题库_总表.json 的副本，含 1081 道题库题 + 200 道样题）
├─ question-id-map.json   App 数字 ID ↔ 源题库 TK-xxxx 的固定映射（生成器维护，勿手改）
└─ topic-map.json         新增题没写分类时，按 13 个专项给的默认章节/分类/分组
```

---

## 一、铁律：只追加、不删除、不重排

两个 App 的学习记录都存在 `localStorage`，并且**只按题目数字 ID 关联**，不保存题干和选项内容。
因此：

| 操作 | 结果 | 生成器行为 |
|---|---|---|
| 末尾追加新题 | 旧记录完整保留 | ✅ 允许，ID 从 `nextId` 顺延 |
| 改题干 / 解析（ID、选项、答案不变） | 记录仍对应原题 | ✅ 允许 |
| 改答案 | 旧“答对/答错”、错题本失真 | ⛔ 默认拦截，需 `--allow-answer-change` |
| 改选项文字（顺序不变） | 旧选择可能指向旧内容 | ⛔ 默认拦截，需 `--allow-option-edit` |
| 调换选项顺序 | 保存的选项下标/字母全部错位 | ⛔ 永远拦截 |
| 删除题目 | 新版留下孤儿记录，经典版丢弃该题统计，历史试卷回看异常 | ⛔ 永远拦截 |
| 中间插入 / 重新编号 | 后面所有记录挂到别的题上 | ⛔ 永远拦截（映射表保证 ID 不变） |

> 需要“下架”某题时，不要删除。可以加一个 `retired: true` 字段并改练习/组卷过滤逻辑，
> 或者在源题库里保留原题、只把题干标注为“已停用”，避免 ID 断档。

---

## 二、日常更新步骤

1. 用新的 `题库_总表.json` 覆盖 `data/question-bank.json`。
2. 跑校验（不写文件）：

   ```bash
   node scripts/build-bank.mjs
   ```

3. 看输出里的 `违规（已阻止写入）`：
   - 有违规 → 按提示修源数据，或确认是否真的需要改旧题；
   - 无违规 → 写入：

   ```bash
   node scripts/build-bank.mjs --write
   ```

4. `git diff --stat` 确认只改了 `www/app-a.html`、`www/app-b.html`、
   `data/question-id-map.json`；正常的内容更新应该只有一行数组变化。
5. `git push`，Actions 会先跑一次题库校验，再编译 IPA；覆盖安装即可，学习记录保留。

### 常用参数

| 参数 | 作用 |
|---|---|
| `--write` | 校验通过后写入两个 HTML 和 ID 映射 |
| `--source <path>` | 用别的源文件试跑，例如临时副本 |
| `--sync-content` | 用源数据覆盖现有题的题干/选项/答案/解析（会引入空格差异，谨慎） |
| `--allow-answer-change` | 允许改旧题答案，输出里会列出需要重置记录的 ID |
| `--allow-option-edit` | 允许改旧题选项文字（仍不允许调换顺序） |

---

## 三、追加新题的写法

在 `data/question-bank.json` 的 `questions` 里新增对象，`source` 必须是 `"题库"`，
`id` 用新的 `TK-xxxx`（不要复用旧 ID）：

```json
{
  "id": "TK-1082",
  "source": "题库",
  "sourceNo": 1082,
  "type": "单选",
  "stem": "题干……",
  "options": [
    { "key": "A", "text": "选项甲" },
    { "key": "B", "text": "选项乙" }
  ],
  "answer": "A",
  "explanation": "解析……",
  "topic": "机器学习",
  "appAChapter": 12,
  "appBCat": "ml",
  "appBGroup": "机器学习算法"
}
```

- `appAChapter`：新版章节下标，`0`–`19`，见 `www/app-a.html` 的 `CHAPTERS`。
- `appBCat`：经典版分类，必须是 `www/app-b.html` 里 `CAT_ORDER` 的键
  （`ethics / law / computer / data / annotation / ml / analysis / hci / media / project / training / ai / general`）。
- `appBGroup`：经典版二级分组，必须是该分类下已有的 `g` 值，否则分组统计会多出一个空组。
- 三个字段都可以省略，此时按 `data/topic-map.json` 里 `topic` 的默认值填充；
  生成器会在输出里提示“使用 topic-map 默认分类”，建议追加后人工复核。

新题的 App 数字 ID 由生成器自动分配（当前 `nextId` 从 1082 开始），并写入
`data/question-id-map.json`，**不要手工改这个文件**。

---

## 四、更新后对答题记录的影响

| 变更 | 新版 `ai_trainer_l3_v3` | 经典版 `ai3_v3_store` / `ai3_v3_practice` / `ai3_v3_exam` |
|---|---|---|
| 追加新题 | 旧记录不变，新题无历史 | 旧记录不变，新题无历史 |
| 改题干/解析 | 记录仍有效 | 记录仍有效 |
| 改答案 | 历史正确率、错题本失真 | 同左 |
| 改选项文字 | 旧选择可能指向旧内容 | 旧字母可能指向旧内容 |
| 调换选项 | 下标错位（新版存原始下标） | 字母错位（经典版存字母） |
| 删除题目 | 孤儿记录；考试回看可能找不到题 | 加载时过滤掉该 ID 的统计/错题/收藏 |

答案或选项确实要改时，生成器会打印需要重置记录的题目 ID；发布前让用户
「设置 → 导出学习记录」备份一份，再覆盖安装验证。

---

## 五、注意事项

- `data/question-bank.json` 里包含 200 道 `source: "样题"` 的题，生成器默认跳过；
  要并入需要先去重（源目录里的 `题库_去重版.csv`），并同步调整模拟考试组卷规则。
- 两个 HTML 里的题量文案已改为动态（`${BANK.length}`、`${EXAM_BLUEPRINT...}`），
  追加题目后不需要再手改数字。
- 生成器默认**保留两版现有文本**（包括各自的空格格式和解析），只校验结构；
  只有加 `--sync-content` 才会用源数据覆盖，届时会出现大量纯空格 diff。
- 新题只能落在已有的 20 个章节、13 个分类和 39 个分组里；要新增分类或章节，
  必须先改 `www/app-a.html` 的 `CHAPTERS` 或 `www/app-b.html` 的 `CATS` / `CAT_ORDER`。
