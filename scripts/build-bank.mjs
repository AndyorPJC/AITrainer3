#!/usr/bin/env node
/**
 * 题库生成器（只追加 / 不删除 / 不重排）
 *
 * 用法：
 *   node scripts/build-bank.mjs            # 校验，不写文件
 *   node scripts/build-bank.mjs --write    # 校验通过后写入 app-a / app-b
 *
 * 可选参数：
 *   --source <path>            指定源 JSON（默认 data/question-bank.json）
 *   --sync-content             用源数据更新现有题的题干/选项/答案/解析
 *   --allow-answer-change      允许修改现有题答案（会提示需要重置该题记录）
 *   --allow-option-edit        允许修改现有题选项文本（不允许改变选项顺序）
 *
 * 规则：
 *   - 只处理 source === "题库" 的题目；样题默认跳过。
 *   - 现有题的 App 数字 ID 由 data/question-id-map.json 固定，永不重新编号。
 *   - 新题只能追加在末尾，ID 从 nextId 顺延。
 *   - 现有题在源题库中找不到 => 视为删除，直接报错。
 *   - 现有题选项顺序变化 => 视为重排，直接报错。
 *   - 现有题答案变化默认报错；确需修改时加 --allow-answer-change，并重置该题记录。
 */

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DATA_DIR = path.join(ROOT, 'data');
const DEFAULT_SOURCE = path.join(DATA_DIR, 'question-bank.json');
const ID_MAP_FILE = path.join(DATA_DIR, 'question-id-map.json');
const TOPIC_MAP_FILE = path.join(DATA_DIR, 'topic-map.json');
const APP_A_FILE = path.join(ROOT, 'www', 'app-a.html');
const APP_B_FILE = path.join(ROOT, 'www', 'app-b.html');

const argv = process.argv.slice(2);
const has = (flag) => argv.includes(flag);
const valueOf = (flag) => {
  const i = argv.indexOf(flag);
  return i >= 0 ? argv[i + 1] : null;
};

const WRITE = has('--write');
const SYNC_CONTENT = has('--sync-content');
const ALLOW_ANSWER_CHANGE = has('--allow-answer-change');
const ALLOW_OPTION_EDIT = has('--allow-option-edit');
const SOURCE_FILE = path.resolve(valueOf('--source') || DEFAULT_SOURCE);

const TYPE_TO_T = { 单选: 's', 多选: 'm', 判断: 'j' };
const norm = (s) => String(s ?? '').replace(/\s+/g, '');
const pad4 = (n) => String(n).padStart(4, '0');

function readText(file) {
  return fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, '');
}

function readJson(file) {
  return JSON.parse(readText(file));
}

function extractArray(html, marker, loose = false) {
  const at = html.indexOf(marker);
  if (at < 0) throw new Error(`找不到标记：${marker}`);
  const start = html.indexOf('[', at + marker.length);
  if (start < 0) throw new Error(`标记后没有数组：${marker}`);
  let depth = 0;
  let inStr = false;
  let esc = false;
  for (let i = start; i < html.length; i++) {
    const ch = html[i];
    if (inStr) {
      if (esc) esc = false;
      else if (ch === '\\') esc = true;
      else if (ch === '"') inStr = false;
      continue;
    }
    if (ch === '"') { inStr = true; continue; }
    if (ch === '[') depth++;
    else if (ch === ']') {
      depth--;
      if (depth === 0) {
        const text = html.slice(start, i + 1);
        return { start, end: i + 1, value: loose ? Function(`return ${text}`)() : JSON.parse(text) };
      }
    }
  }
  throw new Error(`数组没有闭合：${marker}`);
}

function replaceArray(html, marker, value) {
  const { start, end } = extractArray(html, marker);
  return html.slice(0, start) + JSON.stringify(value) + html.slice(end);
}

function sourceType(q) {
  return TYPE_TO_T[q.type] || null;
}

function sourceAnswerArray(q) {
  if (q.type === '判断') return [q.answer === '正确' ? '正确' : '错误'];
  return String(q.answer || '').toUpperCase().split('').filter((ch) => /[A-E]/.test(ch));
}

function sourceAnswerIndices(q) {
  if (q.type === '判断') return q.answer === '正确';
  return sourceAnswerArray(q).map((ch) => ch.charCodeAt(0) - 65).sort((a, b) => a - b);
}

function sameArray(a, b) {
  return JSON.stringify(a) === JSON.stringify(b);
}

function sameMultiset(a, b) {
  if (a.length !== b.length) return false;
  return [...a].map(norm).sort().join('\u0001') === [...b].map(norm).sort().join('\u0001');
}

function questionSignature(q) {
  return norm(q.stem) + '\u0001' + (q.options || []).map((o) => norm(o.text)).join('\u0001');
}

function appBSignature(q) {
  return norm(q.q) + '\u0001' + (q.o || []).map(norm).join('\u0001');
}

function buildAppARow(src, id, chapter) {
  return [
    id,
    sourceType(src),
    chapter,
    src.stem,
    (src.options || []).map((o) => o.text),
    sourceAnswerIndices(src),
    src.explanation || '',
  ];
}

function buildAppBObject(src, id, cat, group) {
  return {
    id,
    t: sourceType(src),
    q: src.stem,
    o: (src.options || []).map((o) => o.text),
    a: sourceAnswerArray(src),
    e: src.explanation || '',
    c: cat,
    g: group,
  };
}

function loadCurrent() {
  const htmlA = readText(APP_A_FILE);
  const htmlB = readText(APP_B_FILE);
  const raw = extractArray(htmlA, 'const RAW=');
  const bank = extractArray(htmlB, 'const BANK=');
  const chapters = extractArray(htmlA, 'const CHAPTERS=').value;
  const catOrder = extractArray(htmlB, 'const CAT_ORDER =', true).value;

  if (raw.value.length !== bank.value.length) {
    throw new Error(`两版题量不一致：app-a=${raw.value.length}，app-b=${bank.value.length}`);
  }

  const problems = [];
  for (let i = 0; i < bank.value.length; i++) {
    const a = raw.value[i];
    const b = bank.value[i];
    if (a[0] !== b.id) problems.push(`第 ${i + 1} 行 ID 不一致：app-a=${a[0]}，app-b=${b.id}`);
    if (a[1] !== b.t) problems.push(`ID ${b.id} 题型不一致：app-a=${a[1]}，app-b=${b.t}`);
    if (norm(a[3]) !== norm(b.q)) problems.push(`ID ${b.id} 题干不一致`);
    if ((a[4] || []).map(norm).join('|') !== (b.o || []).map(norm).join('|')) {
      problems.push(`ID ${b.id} 选项不一致`);
    }
    const aAns = a[1] === 'j' ? [a[5] ? '正确' : '错误'] : (a[5] || []).map((n) => String.fromCharCode(65 + n));
    if (!sameArray(aAns, b.a || [])) problems.push(`ID ${b.id} 答案不一致`);
  }
  if (problems.length) {
    throw new Error('两版现有数据不一致，先修复再生成：\n' + problems.slice(0, 20).join('\n'));
  }

  return { htmlA, htmlB, raw, bank, chapters, catOrder };
}

function loadIdMap(bank, sourceById) {
  if (fs.existsSync(ID_MAP_FILE)) {
    const map = readJson(ID_MAP_FILE);
    if (!map || typeof map !== 'object' || !map.map || typeof map.map !== 'object') {
      throw new Error('data/question-id-map.json 格式不正确');
    }
    return map;
  }

  const map = {};
  const used = new Set();
  for (const q of bank.value) {
    const byNumber = sourceById.get('TK-' + pad4(q.id));
    let src = byNumber;
    if (!src || norm(src.stem) !== norm(q.q)) {
      const sig = appBSignature(q);
      const matches = [...sourceById.values()].filter((s) => questionSignature(s) === sig);
      if (matches.length === 1) src = matches[0];
    }
    if (!src) throw new Error(`无法为现有 ID ${q.id} 找到源题，请检查源题库是否被删改`);
    if (used.has(src.id)) throw new Error(`源题 ${src.id} 被映射到多个 App ID`);
    used.add(src.id);
    map[String(q.id)] = src.id;
  }
  const maxId = Math.max(...bank.value.map((q) => q.id));
  return { nextId: maxId + 1, map };
}

function loadTopicMap() {
  if (!fs.existsSync(TOPIC_MAP_FILE)) return {};
  return readJson(TOPIC_MAP_FILE);
}

function main() {
  if (!fs.existsSync(SOURCE_FILE)) throw new Error(`源题库不存在：${SOURCE_FILE}`);
  const source = readJson(SOURCE_FILE);
  const all = Array.isArray(source.questions) ? source.questions : [];
  const bankSource = all.filter((q) => q.source === '题库');
  const sampleCount = all.length - bankSource.length;
  if (!bankSource.length) throw new Error('源题库里没有 source === "题库" 的题目');

  const sourceById = new Map();
  for (const q of bankSource) {
    if (!q.id) throw new Error('源题缺少 id');
    if (sourceById.has(q.id)) throw new Error(`源题 ID 重复：${q.id}`);
    if (!sourceType(q)) throw new Error(`源题 ${q.id} 题型未知：${q.type}`);
    sourceById.set(q.id, q);
  }

  const current = loadCurrent();
  const idMap = loadIdMap(current.bank, sourceById);
  const topicMap = loadTopicMap();
  const catKeys = new Set(current.catOrder);
  const validCatGroups = new Set(current.bank.value.map((q) => q.c + '\u0001' + q.g));
  const maxExistingId = Math.max(...current.bank.value.map((q) => q.id));

  const violations = [];
  const warnings = [];
  const resetIds = [];
  const mappedSourceIds = new Set();
  const report = {
    sourceBank: bankSource.length,
    sourceSamples: sampleCount,
    existing: current.bank.value.length,
    added: 0,
    stemExactDiff: 0,
    optionExactDiff: 0,
    explanationExactDiff: 0,
    answerDiff: 0,
    stemNormDiff: 0,
    optionNormDiff: 0,
    answerNormDiff: 0,
    categoryFallback: 0,
  };

  // 现有题：保持原顺序、原 ID、原分类；只允许在显式参数下同步内容。
  const appAById = new Map(current.raw.value.map((row) => [row[0], row]));
  const outA = [];
  const outB = [];
  for (const q of current.bank.value) {
    const id = q.id;
    const aRow = appAById.get(id);
    if (!aRow) {
      violations.push(`现有 ID ${id} 在 app-a 中不存在（两版不一致）`);
      continue;
    }
    const tkId = idMap.map[String(id)];
    if (!tkId) {
      violations.push(`现有 ID ${id} 没有稳定映射，拒绝生成（可能被重新编号）`);
      continue;
    }
    const src = sourceById.get(tkId);
    if (!src) {
      violations.push(`现有 ID ${id} 对应的 ${tkId} 已从源题库消失（不允许删除）`);
      continue;
    }
    mappedSourceIds.add(tkId);

    if (sourceType(src) !== q.t) {
      violations.push(`ID ${id} (${tkId}) 题型从 ${q.t} 变成 ${sourceType(src)}，不允许`);
      continue;
    }

    const srcOpts = (src.options || []).map((o) => o.text);
    const srcAns = sourceAnswerArray(src);
    const srcStem = src.stem;
    const srcExp = src.explanation || '';
    const optNormSame = (srcOpts || []).map(norm).join('|') === (q.o || []).map(norm).join('|');
    const optChanged = !optNormSame;
    const ansChanged = !sameArray(srcAns, q.a || []);

    if (srcStem !== q.q) report.stemExactDiff++;
    if (norm(srcStem) !== norm(q.q)) report.stemNormDiff++;
    if (srcOpts.length !== (q.o || []).length) report.optionExactDiff++;
    else if (srcOpts.some((x, idx) => x !== q.o[idx])) report.optionExactDiff++;
    if (optChanged) {
      report.optionNormDiff++;
      if (sameMultiset(srcOpts, q.o || [])) {
        violations.push(`ID ${id} (${tkId}) 选项顺序变化（只允许追加，不允许重排）`);
      } else if (!ALLOW_OPTION_EDIT) {
        violations.push(`ID ${id} (${tkId}) 选项文本变化；确需修改请加 --allow-option-edit，并重置该题记录`);
      } else {
        warnings.push(`ID ${id} (${tkId}) 选项文本将被修改，旧选择记录可能失真`);
        resetIds.push(id);
      }
    }
    if (srcExp !== (q.e || '')) report.explanationExactDiff++;
    if (ansChanged) {
      report.answerDiff++;
      if (norm(srcAns.join('')) !== norm((q.a || []).join(''))) report.answerNormDiff++;
      if (!ALLOW_ANSWER_CHANGE) {
        violations.push(`ID ${id} (${tkId}) 答案变化；确需修改请加 --allow-answer-change，并重置该题记录`);
      } else {
        warnings.push(`ID ${id} (${tkId}) 答案将被修改，历史正确率/错题本会失真`);
        resetIds.push(id);
      }
    }

    if (SYNC_CONTENT) {
      outA.push(buildAppARow(src, id, aRow[2]));
      outB.push(buildAppBObject(src, id, q.c, q.g));
    } else {
      // 默认完全保留两版现有内容（含各自章节/分类与解析），只做结构校验。
      outA.push([id, aRow[1], aRow[2], aRow[3], aRow[4], aRow[5], aRow[6]]);
      outB.push({ id, t: q.t, q: q.q, o: q.o || [], a: q.a || [], e: q.e || '', c: q.c, g: q.g });
    }
  }

  // 新题：只允许追加在末尾，ID 顺延。
  let nextId = Number(idMap.nextId) || maxExistingId + 1;
  if (nextId <= maxExistingId) nextId = maxExistingId + 1;
  const newSources = bankSource.filter((q) => !mappedSourceIds.has(q.id));
  newSources.sort((a, b) => (Number(a.sourceNo) || 0) - (Number(b.sourceNo) || 0));

  for (const src of newSources) {
    const id = nextId++;
    const topic = src.topic || '';
    const fallback = topicMap[topic] || {};
    const chapter = src.appAChapter ?? fallback.appAChapter;
    const cat = src.appBCat ?? fallback.appBCat;
    const group = src.appBGroup ?? fallback.appBGroup;
    if (src.appAChapter == null || src.appBCat == null || src.appBGroup == null) report.categoryFallback++;

    if (!Number.isInteger(chapter) || chapter < 0 || chapter >= current.chapters.length) {
      violations.push(`新题 ${src.id} 缺少有效 appAChapter（0-${current.chapters.length - 1}）`);
      continue;
    }
    if (!cat || !catKeys.has(cat)) {
      violations.push(`新题 ${src.id} 缺少有效 appBCat（${[...catKeys].join('/')}）`);
      continue;
    }
    if (!group) {
      violations.push(`新题 ${src.id} 缺少 appBGroup`);
      continue;
    }
    if (!validCatGroups.has(cat + '\u0001' + group)) {
      violations.push(`新题 ${src.id} 的 appBCat/appBGroup 组合 ${cat}/${group} 不存在；新增分组需先改 www/app-b.html 的 CATS`);
      continue;
    }

    idMap.map[String(id)] = src.id;
    outA.push(buildAppARow(src, id, chapter));
    outB.push(buildAppBObject(src, id, cat, group));
    report.added++;
  }

  // 输出前再做一次硬校验：ID 连续、两版对齐、没有重复。
  const ids = outB.map((q) => q.id);
  if (new Set(ids).size !== ids.length) violations.push('生成结果存在重复 ID');
  for (let i = 0; i < outB.length; i++) {
    if (outA[i][0] !== outB[i].id) violations.push(`生成结果第 ${i + 1} 行两版 ID 不一致`);
  }
  for (let i = 1; i < ids.length; i++) {
    if (ids[i] !== ids[i - 1] + 1) violations.push(`生成结果 ID 不连续：${ids[i - 1]} -> ${ids[i]}`);
  }

  console.log('题库生成检查');
  console.log('─'.repeat(48));
  console.log(`源文件        ${path.relative(ROOT, SOURCE_FILE)}`);
  console.log(`源题库题数    ${report.sourceBank}（跳过样题 ${report.sourceSamples}）`);
  console.log(`现有 App 题数 ${report.existing}`);
  console.log(`本次新增      ${report.added}`);
  console.log(`ID 映射       ${Object.keys(idMap.map).length}`);
  console.log(`现有题文本差异：题干 ${report.stemExactDiff}（归一化后 ${report.stemNormDiff}） / 选项 ${report.optionExactDiff}（归一化后 ${report.optionNormDiff}） / 解析 ${report.explanationExactDiff} / 答案 ${report.answerDiff}`);
  if (report.categoryFallback) console.log(`新题使用 topic-map 默认分类：${report.categoryFallback} 题（建议人工复核）`);
  if (warnings.length) {
    console.log('\n警告');
    for (const w of warnings.slice(0, 30)) console.log('  ! ' + w);
    if (warnings.length > 30) console.log(`  ... 还有 ${warnings.length - 30} 条`);
  }
  if (violations.length) {
    console.log('\n违规（已阻止写入）');
    for (const v of violations.slice(0, 50)) console.log('  x ' + v);
    if (violations.length > 50) console.log(`  ... 还有 ${violations.length - 50} 条`);
    process.exitCode = 1;
    return;
  }
  if (resetIds.length) {
    console.log('\n需要重置记录的题目 ID：' + [...new Set(resetIds)].join(', '));
  }

  if (!WRITE) {
    console.log('\n校验通过。加 --write 写入 www/app-a.html 和 www/app-b.html。');
    return;
  }

  const nextAHtml = replaceArray(current.htmlA, 'const RAW=', outA);
  const nextBHtml = replaceArray(current.htmlB, 'const BANK=', outB);
  fs.writeFileSync(APP_A_FILE, nextAHtml);
  fs.writeFileSync(APP_B_FILE, nextBHtml);
  fs.writeFileSync(ID_MAP_FILE, JSON.stringify({ nextId, map: idMap.map }, null, 2) + '\n');
  console.log(`\n已写入：www/app-a.html（${outA.length} 题）、www/app-b.html（${outB.length} 题）、data/question-id-map.json`);
}

main();
