/* ── SNS/SQS Arena — app.js ────────────────────────────────────────────── */

const API = '';   // same origin

// ── Queue color palette ───────────────────────────────────────────────────

const QUEUE_COLORS = {
  'orders-processing-queue': '#4f8ef7',
  'orders-audit-queue':      '#7c5cfc',
  'payments-queue':          '#f7a14f',
  'high-priority-queue':     '#f74f4f',
  'low-priority-queue':      '#4fc9f7',
  'orders-dlq':              '#888888',
  'payments-dlq':            '#888888',
  'fintrust-batch-jobs':     '#4ff7a1',
  'fintrust-tasks.fifo':     '#f7f74f',
};

function queueColor(name) {
  return QUEUE_COLORS[name] || '#a0aec0';
}

// ── State ─────────────────────────────────────────────────────────────────

let activeQueue = '';          // '' = all
let cachedTopology = null;
let localMessages = [];        // client-side feed (newest first)
let knownMessageIds = new Set();
let isConnected = false;

// ── Utilities ─────────────────────────────────────────────────────────────

function relativeTime(tsMs) {
  const diffMs = Date.now() - tsMs;
  const s = Math.floor(diffMs / 1000);
  if (s < 5)   return 'just now';
  if (s < 60)  return `${s}s ago`;
  const m = Math.floor(s / 60);
  if (m < 60)  return `${m}m ago`;
  const h = Math.floor(m / 60);
  if (h < 24)  return `${h}h ago`;
  return `${Math.floor(h / 24)}d ago`;
}

function prettyJSON(str) {
  try {
    const obj = JSON.parse(str);
    return JSON.stringify(obj, null, 2);
  } catch {
    return str;
  }
}

function escapeHtml(s) {
  return String(s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

// ── Toast notifications ───────────────────────────────────────────────────

function showToast(message, type = 'success') {
  const container = document.getElementById('toastContainer');
  const toast = document.createElement('div');
  toast.className = `toast toast--${type}`;
  toast.textContent = message;
  container.appendChild(toast);

  // Trigger animation
  requestAnimationFrame(() => {
    requestAnimationFrame(() => toast.classList.add('toast--visible'));
  });

  setTimeout(() => {
    toast.classList.remove('toast--visible');
    toast.addEventListener('transitionend', () => toast.remove(), { once: true });
  }, 3000);
}

// ── Topology ──────────────────────────────────────────────────────────────

async function fetchTopology() {
  try {
    const resp = await fetch(`${API}/api/topology`);
    if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
    const data = await resp.json();
    cachedTopology = data;
    renderTopology(data);
    updateTargetSelects(data);
    updateQueueTabs(data);
    setConnected(true);
  } catch (err) {
    setConnected(false);
    console.error('[topology]', err);
  }
}

function renderTopology(data) {
  const { topics, queues, subscriptions } = data;

  // Update counts
  document.getElementById('topicCount').textContent = topics.length;
  document.getElementById('queueCount').textContent = queues.length;

  // ── Topic tree ──
  const topicTree = document.getElementById('topicTree');
  if (!topics.length) {
    topicTree.innerHTML = '<div class="topo-placeholder">No topics found</div>';
  } else {
    topicTree.innerHTML = topics.map(topic => {
      const subs = topic.subscriptions || [];
      const subsHTML = subs.map(sub => {
        const color = queueColor(sub.queue_name);
        const fp = sub.filter_policy;
        const filterBadge = fp
          ? `<span class="filter-badge" title="${escapeHtml(JSON.stringify(fp))}">🔍 filter</span>`
          : '';
        return `
          <div class="topo-sub-row">
            <span class="topo-arrow">→</span>
            <span class="topo-queue-pill" style="border-color:${color};color:${color}">${escapeHtml(sub.queue_name)}</span>
            ${filterBadge}
          </div>`;
      }).join('');

      const topicShort = topic.name.replace('fintrust-', '');
      return `
        <div class="topo-topic-row">
          <span class="topo-topic-name">${escapeHtml(topic.name)}</span>
          <span class="topo-sub-count">${subs.length} sub${subs.length !== 1 ? 's' : ''}</span>
        </div>
        <div class="topo-subs">${subsHTML || '<div class="topo-sub-row topo-no-subs">no subscriptions</div>'}</div>`;
    }).join('');
  }

  // ── Queue list ──
  const queueList = document.getElementById('queueList');
  if (!queues.length) {
    queueList.innerHTML = '<div class="topo-placeholder">No queues found</div>';
  } else {
    queueList.innerHTML = queues.map(q => {
      const color = queueColor(q.name);
      const fifoTag  = q.fifo    ? '<span class="tag tag--fifo">FIFO</span>' : '';
      const dlqTag   = q.is_dlq  ? '<span class="tag tag--dlq">DLQ</span>'  : '';
      const hasDlqTag = q.has_dlq && q.dlq_name
        ? `<span class="tag tag--hasdlq" title="DLQ: ${escapeHtml(q.dlq_name)}">↳ DLQ</span>`
        : '';
      const msgBadge = `<span class="msg-count" style="background:${color}22;color:${color};border-color:${color}55">${q.messages}</span>`;
      const inFlight = q.in_flight > 0
        ? `<span class="inflight-badge">${q.in_flight} in-flight</span>`
        : '';

      return `
        <div class="topo-queue-row">
          <span class="topo-queue-name" style="color:${color}">${escapeHtml(q.name)}</span>
          <span class="topo-queue-meta">
            ${msgBadge}${inFlight}${fifoTag}${dlqTag}${hasDlqTag}
          </span>
        </div>`;
    }).join('');
  }
}

// ── Queue tabs in feed ────────────────────────────────────────────────────

function updateQueueTabs(data) {
  const { queues } = data;
  const tabsEl = document.getElementById('feedTabs');

  // Collect existing tab names (excluding "All")
  const existing = new Set(
    [...tabsEl.querySelectorAll('.tab-btn[data-queue]')]
      .filter(b => b.dataset.queue !== '')
      .map(b => b.dataset.queue)
  );

  queues.forEach(q => {
    if (existing.has(q.name)) return;
    const btn = document.createElement('button');
    btn.className = 'tab-btn';
    btn.dataset.queue = q.name;
    btn.style.setProperty('--tab-color', queueColor(q.name));

    const dot = document.createElement('span');
    dot.className = 'tab-dot';
    dot.style.background = queueColor(q.name);
    btn.appendChild(dot);
    btn.appendChild(document.createTextNode(q.name));
    tabsEl.appendChild(btn);
  });

  // Mark active
  tabsEl.querySelectorAll('.tab-btn').forEach(btn => {
    btn.classList.toggle('active', btn.dataset.queue === activeQueue);
  });
}

// ── Message feed ──────────────────────────────────────────────────────────

async function fetchMessages() {
  const url = activeQueue
    ? `${API}/api/messages?queue=${encodeURIComponent(activeQueue)}`
    : `${API}/api/messages`;

  try {
    const resp = await fetch(url);
    if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
    const messages = await resp.json();

    // Merge new messages into local cache
    let added = 0;
    messages.forEach(msg => {
      if (!knownMessageIds.has(msg.id)) {
        knownMessageIds.add(msg.id);
        localMessages.unshift(msg);
        added++;
      }
    });

    if (added > 0 || localMessages.length === 0) {
      renderMessages();
    }

    // Update timestamps in existing cards every cycle
    updateTimestamps();

  } catch (err) {
    console.error('[messages]', err);
  }
}

function renderMessages() {
  const feedEl = document.getElementById('feedMessages');

  const filtered = activeQueue
    ? localMessages.filter(m => m.queue === activeQueue)
    : localMessages;

  if (!filtered.length) {
    feedEl.innerHTML = '<div class="feed-empty">No messages yet. Run <code>./data/seed_data.sh</code> to populate.</div>';
    return;
  }

  feedEl.innerHTML = filtered.slice(0, 200).map(msg => {
    const color = queueColor(msg.queue);
    const prettyBody = prettyJSON(msg.body || '');
    const timeStr = relativeTime(msg.timestamp_ms);
    const subjectLine = msg.subject
      ? `<div class="msg-subject">${escapeHtml(msg.subject)}</div>`
      : '';

    const attrPills = Object.entries(msg.attributes || {}).map(([k, v]) =>
      `<span class="attr-pill"><span class="attr-key">${escapeHtml(k)}</span><span class="attr-val">${escapeHtml(v)}</span></span>`
    ).join('');

    return `
      <div class="msg-card" style="border-left-color:${color}" data-id="${escapeHtml(msg.id)}">
        <div class="msg-card-header">
          <span class="queue-badge" style="background:${color}22;color:${color};border-color:${color}55">${escapeHtml(msg.queue)}</span>
          ${subjectLine}
          <span class="msg-time" data-ts="${msg.timestamp_ms}">${timeStr}</span>
        </div>
        <pre class="msg-body">${escapeHtml(prettyBody)}</pre>
        ${attrPills ? `<div class="msg-attrs">${attrPills}</div>` : ''}
        <div class="msg-id">ID: ${escapeHtml(msg.id)}</div>
      </div>`;
  }).join('');
}

function updateTimestamps() {
  document.querySelectorAll('.msg-time[data-ts]').forEach(el => {
    el.textContent = relativeTime(Number(el.dataset.ts));
  });
}

// ── Publish form ──────────────────────────────────────────────────────────

function updateTargetSelects(data) {
  const sel = document.getElementById('targetSelect');
  const isSNS = document.getElementById('radioSNS').checked;
  const current = sel.value;

  sel.innerHTML = '';

  if (isSNS) {
    (data.topics || []).forEach(t => {
      const opt = document.createElement('option');
      opt.value = t.arn;
      opt.textContent = t.name;
      sel.appendChild(opt);
    });
  } else {
    (data.queues || []).forEach(q => {
      const opt = document.createElement('option');
      opt.value = q.name;
      opt.textContent = q.name + (q.fifo ? ' (FIFO)' : '');
      sel.appendChild(opt);
    });
  }

  // Restore previous selection if still valid
  if (current) {
    sel.value = current;
  }

  updateGroupIdVisibility();
}

function updateGroupIdVisibility() {
  const isSQS = document.getElementById('radioSQS').checked;
  const sel = document.getElementById('targetSelect');
  const isFIFO = isSQS && sel.value && sel.value.includes('.fifo');
  document.getElementById('groupIdField').style.display = isFIFO ? '' : 'none';
}

function addAttrRow(key = '', value = '') {
  const container = document.getElementById('attrRows');
  const row = document.createElement('div');
  row.className = 'attr-row';
  row.innerHTML = `
    <input type="text" class="attr-input attr-key-input" placeholder="key" value="${escapeHtml(key)}" />
    <span class="attr-eq">=</span>
    <input type="text" class="attr-input attr-val-input" placeholder="value" value="${escapeHtml(value)}" />
    <button class="btn-remove-attr" title="Remove">✕</button>`;
  row.querySelector('.btn-remove-attr').addEventListener('click', () => row.remove());
  container.appendChild(row);
}

function getAttributes() {
  const attrs = {};
  document.querySelectorAll('#attrRows .attr-row').forEach(row => {
    const key = row.querySelector('.attr-key-input').value.trim();
    const val = row.querySelector('.attr-val-input').value.trim();
    if (key) attrs[key] = val;
  });
  return attrs;
}

async function publishMessage() {
  const isSNS = document.getElementById('radioSNS').checked;
  const target = document.getElementById('targetSelect').value;
  const message = document.getElementById('messageInput').value.trim();
  const attrs = getAttributes();
  const groupId = document.getElementById('groupIdInput').value.trim();

  if (!target) { showToast('Select a target', 'error'); return; }
  if (!message) { showToast('Enter a message body', 'error'); return; }

  const btn = document.getElementById('publishBtn');
  btn.disabled = true;
  btn.textContent = 'Sending…';

  try {
    let resp, body;
    if (isSNS) {
      resp = await fetch(`${API}/api/publish`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ topic_arn: target, message, attributes: attrs }),
      });
    } else {
      const payload = { queue_name: target, message, attributes: attrs };
      if (groupId) payload.group_id = groupId;
      resp = await fetch(`${API}/api/send`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload),
      });
    }

    body = await resp.json();

    if (resp.ok && body.status === 'ok') {
      showToast(`✓ Published · ID: ${body.message_id}`, 'success');
      document.getElementById('messageInput').value = '';
    } else {
      showToast(`Error: ${body.error || 'Unknown error'}`, 'error');
    }
  } catch (err) {
    showToast(`Network error: ${err.message}`, 'error');
  } finally {
    btn.disabled = false;
    btn.textContent = 'Publish';
  }
}

// ── Live indicator ────────────────────────────────────────────────────────

function setConnected(state) {
  isConnected = state;
  const dot = document.getElementById('liveDot');
  const label = document.getElementById('liveLabel');
  dot.className = state ? 'live-dot live-dot--on' : 'live-dot live-dot--off';
  label.textContent = state ? 'live' : 'disconnected';

  if (state) {
    document.getElementById('lastUpdated').textContent =
      `Updated ${new Date().toLocaleTimeString()}`;
  }
}

// ── Clear local feed ──────────────────────────────────────────────────────

function clearFeed() {
  localMessages = [];
  knownMessageIds = new Set();
  renderMessages();
}

// ── Event wiring ──────────────────────────────────────────────────────────

document.addEventListener('DOMContentLoaded', () => {

  // Tab clicks
  document.getElementById('feedTabs').addEventListener('click', e => {
    const btn = e.target.closest('.tab-btn');
    if (!btn) return;
    activeQueue = btn.dataset.queue;
    document.querySelectorAll('.tab-btn').forEach(b => b.classList.toggle('active', b === btn));
    renderMessages();
  });

  // Target type change
  document.querySelectorAll('input[name="targetType"]').forEach(radio => {
    radio.addEventListener('change', () => {
      document.getElementById('targetLabel').textContent =
        document.getElementById('radioSNS').checked ? 'Topic' : 'Queue';
      if (cachedTopology) updateTargetSelects(cachedTopology);
    });
  });

  // Queue select change (show/hide group ID for FIFO)
  document.getElementById('targetSelect').addEventListener('change', updateGroupIdVisibility);

  // Add attribute row
  document.getElementById('addAttrBtn').addEventListener('click', () => addAttrRow());

  // Publish button
  document.getElementById('publishBtn').addEventListener('click', publishMessage);

  // Clear feed
  document.getElementById('clearFeedBtn').addEventListener('click', clearFeed);

  // ── Initial loads ──
  fetchTopology();
  fetchMessages();

  // ── Poll intervals ──
  setInterval(fetchTopology, 5000);
  setInterval(fetchMessages, 2000);
  setInterval(updateTimestamps, 10000);
});
