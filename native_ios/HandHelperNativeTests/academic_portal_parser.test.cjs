// Run with jsdom available in NODE_PATH; this executes the exact WKWebView script.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { JSDOM } = require('jsdom');
const root = path.resolve(__dirname, '..');
const swift = fs.readFileSync(path.join(root, 'HandHelperNative/Settings/DataImport/AcademicPortalView.swift'), 'utf8');
const parser = fs.readFileSync(path.join(root, 'TimetableBridge/Timetable.js'), 'utf8');
const source = parser + '\nreturn readAcademicPage(document);';
const html = fs.readFileSync(path.join(__dirname, 'Fixtures/ynnu-timetable-sanitized.html'), 'utf8');
function parse(document, url = 'https://jwmis.ynnu.edu.cn/jsxsd/xskb/xskb_list.do') {
  const dom = new JSDOM(document, { url, runScripts: 'outside-only' });
  return JSON.parse(dom.window.eval(`(function(){${source}})()`));
}
const result = parse(html);
assert.equal(result.term, '2026-2027-1');
assert.equal(new Set(result.entries.map(e => e.name)).size, 5);
assert.equal(result.entries.length, 11);
assert.equal(result.notes.length, 2);
assert.ok(result.entries.every(e => e.teacher === '教师甲(讲师)' && e.classroom === '教学楼甲101'));
assert.equal(result.entries.filter(e => e.classLabel === '(教学组01)').length, 4);
const rule = (name, day, first, last, weeks) => assert.ok(result.entries.some(e =>
  e.name === name && e.weekday === day && e.startPeriod === first && e.endPeriod === last &&
  e.weeks.join(',') === weeks.join(',')), `${name} ${day} ${first}`);
const range = (a,b) => Array.from({length:b-a+1}, (_,i) => a+i);
rule('开源大数据技术', 1, 1, 2, range(1,18));
rule('开源大数据技术', 1, 3, 4, range(1,18));
rule('机器学习', 4, 1, 2, [1,3,5,7,9,11,13,15]);
for (const first of [5,7]) rule('机器学习', 2, first, first+1, range(1,16));
for (const first of [5,7]) rule('Python数据分析与可视化技术', 3, first, first+1, range(1,16));
rule('形势与政策（五）', 4, 5, 6, [6,9,12,15]);
rule('就业指导', 4, 5, 6, [13]);
rule('就业指导', 4, 5, 6, [14]);
rule('就业指导', 1, 7, 8, [9,10,12,14,15,16]);
assert.throws(() => parse(html, 'https://portal.ynnu.edu.cn/'));
assert.throws(() => parse('<html></html>'));
console.log('Academic portal parser: 11 rules, 5 courses and 2 notes verified');

const menu = swift.split('let menu = """')[1].split('"""')[0];
const student = '<li data-sjcode="NEW_XSD_PYGL_WDKB_XQLLKB" data-url="/xskb/xskb_list.do"></li><iframe id="Frame0"></iframe>';
function recognizesMenu(markup, url = 'https://jwmis.ynnu.edu.cn/jsxsd/') {
  const dom = new JSDOM(markup, {url, runScripts: 'outside-only'});
  try { return dom.window.eval('(function(){' + menu + '})()'); }
  finally { dom.window.close(); }
}
assert.equal(recognizesMenu(student), true);
assert.equal(recognizesMenu(student, 'https://portal.ynnu.edu.cn/'), false);
assert.equal(recognizesMenu(student + '<input type="password">'), false);
assert.equal(recognizesMenu('<iframe id="Frame0"></iframe>'), false);
assert.equal(recognizesMenu('<a href="/jsxsd/xskb/xskb_list.do">课表</a>'), true);

function share(markup, url, prepare = () => {}) {
  const dom = new JSDOM(markup, {url, runScripts: 'outside-only'});
  try {
    prepare(dom.window.document);
    dom.window.eval(parser);
    const results = [];
    dom.window.ExtensionPreprocessingJS.run({completionFunction: value => results.push(value)});
    assert.equal(results.length, 1);
    return results[0];
  } finally { dom.window.close(); }
}
const official = 'https://jwmis.ynnu.edu.cn/jsxsd/xskb/xskb_list.do';
const shell = 'https://jwmis.ynnu.edu.cn/jsxsd/';
const frame = '<iframe src="' + official + '"></iframe>';
const populate = doc => {
  const child = doc.querySelector('iframe').contentDocument;
  child.open();
  child.write(html);
  child.close();
};
assert.deepEqual(JSON.parse(share(html, official + '?ticket=secret').timetable), result);
assert.deepEqual(JSON.parse(share(frame, shell, populate).timetable), result);
assert.equal(share(frame, 'https://portal.ynnu.edu.cn/', populate).status, 'missing');
assert.equal(share(frame.replace('<iframe', '<iframe hidden'), shell, populate).status, 'missing');
assert.equal(share(html, official.replace('https:', 'http:')).status, 'missing');
assert.equal(share(html, official.replace('edu.cn', 'edu.cn.example.org')).status, 'missing');
assert.equal(share('<input type=password>', official).status, 'invalid');
assert.equal(share(html.replace('value=""', 'value="2"'), official).status, 'week');
console.log('Safari action: top page, iframe, origin, hidden frame, expired login and week guards passed');
