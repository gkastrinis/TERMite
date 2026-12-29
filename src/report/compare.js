(() => {
    const viewer = document.querySelector('#viewer');
    const output = viewer.querySelector('main');
    const swap = viewer.querySelector('#swap');
    const mode = viewer.querySelector('#mode');
    const stages = [...document.querySelectorAll('main > section')];
    const selectors = [...viewer.querySelectorAll('select')];
    for (const select of selectors) {
        document.querySelectorAll('nav a').forEach((a, i) => select.add(new Option(a.textContent, i)));
    }
    const [left, right] = selectors;
    let single = false;

    function copy(node, side) {
        const clone = node.cloneNode(true);
        clone.removeAttribute('id');
        clone.querySelectorAll('article').forEach(a => {
            a.removeAttribute('id');
            a.dataset.side = side;
        });
        clone.dataset.side = side;
        return clone;
    }

    // One grid row per key, even when normalization produces several descendants.
    function aligned(title, key, columns) {
        const rows = new Map();
        columns.forEach((stage, side) => {
            for (const node of stage.querySelectorAll('[data-' + key + ']')) {
                const id = node.dataset[key];
                if (!rows.has(id)) rows.set(id, columns.map(() => document.createElement('div')));
                rows.get(id)[side].append(copy(node, side));
            }
        });
        if (!rows.size) return;
        const group = document.createElement('div');
        group.append(document.createElement('h3'));
        group.firstChild.textContent = title;
        const keys = [...rows.keys()].sort(key === 'origin' ? (a, b) => a - b : undefined);
        for (const id of keys) {
            const row = document.createElement('div');
            row.className = 'columns row';
            row.append(...rows.get(id));
            group.append(row);
        }
        output.append(group);
    }

    function render() {
        const columns = selectors.slice(0, single ? 1 : 2).map(select => stages[select.selectedIndex]);
        viewer.classList.toggle('single', single);
        right.parentElement.hidden = swap.hidden = single;
        mode.textContent = single ? 'Compare' : 'Single view';
        columns.forEach((stage, i) => {
            selectors[i].nextElementSibling.textContent = stage === stages[0] ? 'Source file'
                : stage.querySelector('p').textContent + ' · ' + stage.querySelector('small').textContent;
        });
        output.replaceChildren();
        if (single || columns.includes(stages[0])) {
            output.className = 'columns';
            columns.forEach((stage, i) => output.append(copy(stage, i)));
        } else {
            output.className = '';
            aligned('Relations', 'relation', columns);
            aligned('Rules', 'origin', columns);
        }
    }

    function update() {
        render();
        history.replaceState(null, '', '#' + left.value + (single ? '' : '/' + right.value));
    }

    const match = location.hash.match(/^#(\d+)(?:\/(\d+))?$/);
    left.value = stages[match?.[1]] ? match[1] : '1';
    right.value = stages[match?.[2]] ? match[2] : String(Math.min(2, stages.length - 1));
    single = !!match && !match[2];
    left.onchange = right.onchange = update;
    swap.onclick = () => { [left.value, right.value] = [right.value, left.value]; update(); };
    mode.onclick = () => { single = !single; update(); };
    output.onclick = event => {
        const link = event.target.closest('article a');
        if (!link) return;
        event.preventDefault();
        const origin = link.closest('article').dataset.origin;
        const side = single ? 0 : 1 - Number(link.closest('[data-side]').dataset.side);
        selectors[side].value = '1';
        update();
        const target = output.querySelector(`article[data-side="${side}"][data-origin="${origin}"]`);
        target.tabIndex = -1;
        target.focus();
        target.scrollIntoView({block: 'center'});
    };
    render();
    document.querySelector('nav').remove();
    document.querySelector('body > main').remove();
    viewer.hidden = false;
    document.body.classList.add('interactive');
})();
