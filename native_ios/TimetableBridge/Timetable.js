function readAcademicPage(document) {
    const location = document.location;
    if (location.protocol !== 'https:' || location.hostname !== 'jwmis.ynnu.edu.cn' ||
        (location.port && location.port !== '443') || location.pathname !== '/jsxsd/xskb/xskb_list.do') {
        throw new Error('页面已变化');
    }
    const table = document.querySelector('table#kbtable');
    const term = document.querySelector('[name=xnxq01id]');
    const week = document.querySelector('[name=zc]');
    if (!table || !term || !week) throw new Error('页面不是完整的学期课表');
    if (week.value !== '') throw new Error('请先在网页中选择全部周次');
    // Adapted from ShiGuangSchedule/shiguang_warehouse JSNU_01.js (MIT).
    // https://github.com/ShiGuangSchedule/shiguang_warehouse/tree/6884987abf95976268c393d1750d175155883351
    function parseWeeks(value) {
        const odd = /单/.test(value), even = /双/.test(value);
        if (odd && even) throw new Error('周次单双周冲突');
        const expression = value.replace(/[（(]周[）)]/g, '').replace(/[（(]?[单双]周?[）)]?/g, '')
            .replace(/[周第\s]/g, '').replace(/[，、]/g, ',').replace(/[—–－]/g, '-');
        const result = new Set();
        for (const part of expression.split(',')) {
            if (!part) continue;
            const match = part.match(/^(\d+)(?:-(\d+))?$/);
            if (!match) throw new Error('无法识别周次');
            const start = Number(match[1]), end = Number(match[2] || match[1]);
            if (start < 1 || end < start || end > 60) throw new Error('周次超出范围');
            for (let i = start; i <= end; i++) if ((!odd || i % 2) && (!even || !(i % 2))) result.add(i);
        }
        return [...result].sort((a, b) => a - b);
    }
    const entries = [], seen = new Set();
    let notes = [];
    for (const row of table.rows) {
        const cells = Array.from(row.cells);
        if (cells.length === 2 && cells[0].textContent.includes('备注')) {
            const rawNotes = cells[1].textContent.split(/[;；]/).map(x => x.trim()).filter(Boolean);
            notes = rawNotes.filter(note => {
                const short = note.match(/^(.+?)\s*\(([\d,，-]+)\)$/);
                if (!short) return true;
                const name = short[1].replace(/\s/g, '');
                return !rawNotes.some(other => other !== note &&
                    other.replace(/\s/g, '').startsWith(name) &&
                    other.includes(short[2] + '周'));
            });
            continue;
        }
        if (cells.length !== 8 || cells[0].tagName !== 'TH') continue;
        for (let day = 1; day <= 7; day++) {
            for (const node of cells[day].querySelectorAll('.kbcontent')) {
                for (const block of node.innerHTML.split(/-{10,}\s*<br\s*\/?>/i)) {
                    const section = document.createElement('div');
                    section.innerHTML = block;
                    section.querySelectorAll('.item-box').forEach(item => item.remove());
                    const first = Array.from(section.childNodes).find(n => n.nodeType === 3 && n.textContent.trim());
                    const name = first?.textContent.trim();
                    const time = section.querySelector('font[title="周次(节次)"]')?.textContent.trim();
                    if (!name && !time) continue;
                    if (!name || !time) throw new Error('课程信息不完整');
                    const period = time.match(/\[(\d+)\s*[-至]\s*(\d+)节\]/);
                    if (!period) throw new Error('课程缺少实际节次');
                    const weeks = parseWeeks(time.slice(0, time.indexOf('[')));
                    if (!weeks.length) throw new Error('课程缺少周次');
                    const teacher = section.querySelector('font[title="老师"],font[title="教师"]')?.textContent.trim() || null;
                    const classroom = section.querySelector('font[title="教室"]')?.textContent.trim() || null;
                    const classLabel = Array.from(section.childNodes)
                        .filter(n => n.nodeType === 3).map(n => n.textContent.trim())
                        .find(x => /^[（(][^（）()]+[）)]$/.test(x)) || null;
                    const startPeriod = Number(period[1]), endPeriod = Number(period[2]);
                    const key = JSON.stringify([day, startPeriod, endPeriod, name, weeks, teacher, classroom, classLabel]);
                    if (seen.has(key)) continue;
                    seen.add(key);
                    entries.push({index: entries.length, weekday: day, name, teacher, classroom, classLabel, weeks, startPeriod, endPeriod});
                }
            }
        }
    }
    if (!entries.length && !notes.length) throw new Error('课表为空或页面结构已变化');
    return JSON.stringify({term: term.value, week: week.value, entries, notes});
}

// Safari invokes this object only when the user selects the action.
var ExtensionPreprocessingJS = {
    run(args) {
        function findPage(doc) {
            if (doc.location.origin !== 'https://jwmis.ynnu.edu.cn') return null;
            if (doc.location.pathname === '/jsxsd/xskb/xskb_list.do') return doc;
            for (const frame of doc.querySelectorAll('iframe,frame')) {
                if (frame.hidden || doc.defaultView.getComputedStyle(frame).display === 'none') continue;
                let child;
                try { child = frame.contentDocument; } catch (_) { continue; }
                if (!child) continue;
                const found = findPage(child);
                if (found) return found;
            }
            return null;
        }
        let result;
        try {
            const page = findPage(document);
            if (!page) result = {status: 'missing'};
            else if (page.querySelector('[name=zc]')?.value) result = {status: 'week'};
            else result = {status: 'ok', timetable: readAcademicPage(page)};
        } catch (_) {
            result = {status: 'invalid'};
        }
        args.completionFunction(result);
    }
};
