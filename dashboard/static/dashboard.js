"use strict";

const $ = (id) => document.getElementById(id);
const state = {
  data: null, view: "denied", metric: "p95_ms", expanded: null,
  loading: false, stale: false, activityPending: false,
};
const amount = new Intl.NumberFormat();
const benchmarkMetrics = {
  p95_ms: {label: "p95", suffix: " ms", latency: true},
  p99_ms: {label: "p99", suffix: " ms", latency: true},
  requests_per_sec: {label: "Throughput", suffix: " req/s", latency: false},
  error_pct: {label: "Error rate", suffix: "%", latency: false},
};
const millis = new Intl.NumberFormat(undefined, {maximumFractionDigits: 2});
const clock = new Intl.DateTimeFormat(undefined, {hour: "2-digit", minute: "2-digit", hour12: false});
const dateOnly = new Intl.DateTimeFormat(undefined, {dateStyle: "medium"});
const absoluteTime = new Intl.DateTimeFormat(undefined, {dateStyle: "medium", timeStyle: "short"});
const WINDOW_BUCKETS = 12;
const BUCKET_MS = 5 * 60 * 1000;

function element(tag, className, text = "") {
  const node = document.createElement(tag);
  if (className) node.className = className;
  node.textContent = text;
  return node;
}

function formatTime(value, format) {
  const time = Date.parse(value);
  return Number.isFinite(time) ? format.format(time) : "—";
}

function rulesFor(event) {
  const codes = [...new Set((event.message || "").match(/\bR[1-3]:/g) || [])];
  return codes.length ? codes.map((code) => code.slice(0, -1)).join(" / ") : (event.rule || "—");
}

function denialCount(events) {
  return events.reduce((sum, event) => sum + event.count, 0);
}

function activityTime(event) {
  return Date.parse(event.time);
}


function renderStatus() {
  const {cluster, audit} = state.data;
  const live = audit.source === "live";
  const current = live && !state.stale;
  $("source").classList.toggle("live", current);
  $("source").classList.toggle("stale", state.stale);
  $("source").lastElementChild.textContent =
    state.stale ? "Data stale" : live ? "Live cluster" : "Recorded snapshot";
  const updateLabel = live ? (current ? "Cluster updated " : "Last cluster update ") : "Snapshot recorded ";
  $("updated").textContent = audit.at ? updateLabel + formatTime(audit.at, absoluteTime) : "";
  $("notice").hidden = current;
  $("notice").textContent = state.stale ? "Refresh failed. Showing the last successful snapshot." :
    live ? "" : `${audit.reason}. Audit activity below is from the bundled lab run.`;

  $("mode").textContent = cluster.mode || "—";
  $("mode").dataset.active = String(current && cluster.mode === "Deny");
  $("mode").dataset.stale = String(state.stale && Boolean(cluster.mode));
  $("mode-note").textContent = cluster.mode ?
    (state.stale ? "Last known policy mode" : "Kyverno policy mode") : "Live mode unavailable";
  $("ready").textContent = cluster.nodes.length ?
    `${cluster.nodes.filter((node) => node.ready).length} / ${cluster.nodes.length}` : "—";
  $("ready").dataset.active = String(current && cluster.nodes.length > 0 &&
    cluster.nodes.every((node) => node.ready));
  $("ready").dataset.stale = String(state.stale && Boolean(cluster.nodes.length));
  $("nodes-note").textContent = cluster.nodes.length ?
    (state.stale ? "Last known node readiness" : "Cluster availability") : "Live node status unavailable";
  const blocked = denialCount(audit.denied);
  $("blocked").textContent = amount.format(blocked);
  $("blocked").dataset.positive = String(blocked > 0);
  $("violations").textContent = amount.format(audit.violations.length);
  $("violations").dataset.positive = String(audit.violations.length > 0);

  const items = cluster.nodes.map((node) => {
    const item = element("div", "node-item");
    const name = element("div");
    name.append(element("strong", "", node.name), element("small", "", node.pool));
    const status = element("div", current && node.ready ? "node-status ready" : "node-status");
    const label = node.ready ? "Ready" : "Unavailable";
    status.append(element("i"), document.createTextNode(state.stale ? `Last seen: ${label}` : label));
    item.append(name, status);
    return item;
  });
  $("node-list").replaceChildren(...(items.length ? items : [
    element("div", "empty", "Connect to the kind lab to see live worker placement and readiness."),
  ]));
}

function renderActivity() {
  const {audit} = state.data;
  const input = $("search").value.trim().toLowerCase();
  const team = $("team").value;
  const candidates = audit[state.view];
  const shown = [...candidates].sort((a, b) => (activityTime(b) || 0) - (activityTime(a) || 0)).filter((event) =>
    (!team || event.team === team) &&
    (!input || [
      event.resource_name, event.resource_kind, event.namespace, event.policy,
      event.team, rulesFor(event), event.message,
    ].some((value) => value?.toLowerCase().includes(input)))
  );

  $("denied-tab-count").textContent = amount.format(denialCount(audit.denied));
  $("violations-tab-count").textContent = audit.violations.length;
  const records = `${shown.length} of ${candidates.length} records`;
  $("activity-count").textContent = state.view === "denied" ?
    `${records} · ${amount.format(denialCount(shown))} denial occurrences shown` : records;
  $("activity-empty").hidden = Boolean(shown.length);
  $("activity-empty").textContent = candidates.length ?
    "No records match your search and team filters." :
    state.view === "denied" ? "No retained admission denials." : "No current violations.";
  $("activity-rows").replaceChildren();

  shown.forEach((event, index) => {
    const key = event.event_id || JSON.stringify([state.view, event.namespace, event.resource_kind,
      event.resource_name, event.policy, event.rule, event.time, event.message]);
    const row = element("tr");
    const resource = element("td");
    const button = element("button", "resource-name", event.resource_name || "Unnamed resource");
    const detailId = `activity-detail-${index}`;
    button.type = "button";
    button.setAttribute("aria-controls", detailId);
    button.setAttribute("aria-expanded", String(state.expanded === key));
    const occurrences = state.view === "denied" && event.count > 1 ? ` · ${event.count} grouped denials` : "";
    resource.append(button, element("small", "resource-type", `${event.resource_kind} · ${event.namespace}${occurrences}`));
    const teamCell = element("td"); teamCell.append(element("span", "team-chip", event.team));
    const ruleCell = element("td"); ruleCell.append(element("span", "rule-chip", rulesFor(event)));
    const seen = element("td", "", formatTime(event.time, clock));
    if (event.time) seen.title = formatTime(event.time, absoluteTime);
    row.append(resource, teamCell, ruleCell, seen);
    const detailRow = element("tr");
    detailRow.id = detailId;
    detailRow.hidden = state.expanded !== key;
    const detail = element("td", "detail-cell", event.message || "No policy message.");
    detail.colSpan = 4;
    detailRow.append(detail);
    button.addEventListener("click", () => {
      const previous = $("activity-rows").querySelector('button[aria-expanded="true"]');
      if (previous && previous !== button) {
        previous.setAttribute("aria-expanded", "false");
        $(previous.getAttribute("aria-controls")).hidden = true;
      }
      state.expanded = state.expanded === key ? null : key;
      detailRow.hidden = state.expanded !== key;
      button.setAttribute("aria-expanded", String(!detailRow.hidden));
    });
    $("activity-rows").append(row, detailRow);
  });
}

function updateTeams() {
  const team = $("team");
  const selected = team.value;
  const {audit} = state.data;
  const teams = [...new Set([...audit.denied, ...audit.violations].map((event) => event.team))].sort();
  team.replaceChildren(new Option("All teams", ""), ...teams.map((name) => new Option(name, name)));
  if (teams.includes(selected)) team.value = selected;
}

function refreshActivity() {
  if ($("activity").contains(document.activeElement)) {
    state.activityPending = true;
    return;
  }
  state.activityPending = false;
  updateTeams();
  renderActivity();
}


function renderBenchmark() {
  const benchmarks = state.data.benchmarks;
  const metric = state.metric;
  const display = benchmarkMetrics[metric];
  const dates = benchmarks.flatMap((sample) => [sample.recorded_from, sample.recorded_to]).filter(Boolean).sort();
  const recorded = $("benchmark-recorded");
  if (state.data.demo?.state === "running") {
    recorded.textContent = "Measurements from this demo";
    recorded.removeAttribute("title");
  } else if (dates.length) {
    const first = formatTime(dates[0], dateOnly);
    const last = formatTime(dates.at(-1), dateOnly);
    recorded.textContent = first === last ? `Recorded ${last}` : `Recorded ${first} – ${last}`;
    recorded.title = `${formatTime(dates[0], absoluteTime)} – ${formatTime(dates.at(-1), absoluteTime)}`;
  } else {
    recorded.textContent = "Benchmark recording date unavailable";
    recorded.removeAttribute("title");
  }
  if (!benchmarks.length) {
    const message = state.data.demo?.state === "running" ?
      "Run results will appear here as measurements finish." : "No recorded benchmark results.";
    $("benchmark").replaceChildren(element("div", "empty", message));
    $("benchmark-note").textContent = "";
    return;
  }
  const maximum = Math.max(1, ...benchmarks.map((sample) => sample[metric]));
  $("benchmark").replaceChildren(...benchmarks.map((sample) => {
    const row = element("div", "bench-row");
    const track = element("span", "bench-track");
    row.dataset.scenario = sample.key;
    track.setAttribute("aria-hidden", "true");
    const bar = element("span");
    bar.style.width = `${100 * sample[metric] / maximum}%`;
    track.append(bar);
    const placement = sample.nodes.length ? ` · ${sample.nodes.join(", ")}` : "";
    const runDate = sample.recorded_to ? ` · last run ${formatTime(sample.recorded_to, absoluteTime)}` : "";
    row.title = `${sample.samples} repetitions${placement}${runDate}`;
    row.append(element("span", "", sample.label), track,
      element("strong", "", `${millis.format(sample[metric])}${display.suffix}`));
    return row;
  }));
  const baseline = benchmarks.find((sample) => sample.key === "baseline");
  const compliant = benchmarks.find((sample) => sample.key === "D");
  const note = $("benchmark-note");
  note.replaceChildren();
  if (!display.latency) {
    note.textContent = metric === "requests_per_sec" ?
      "Median requests served per second. Higher is better." :
      "Median percentage of requests that failed. Lower is better.";
  } else if (baseline?.[metric] > 0 && compliant) {
    const change = (compliant[metric] / baseline[metric] - 1) * 100;
    const signed = `${change > 0 ? "+" : ""}${change.toFixed(1)}%`;
    const percentile = display.label;
    const target = ["p95_ms", "p99_ms"].map((key) =>
      baseline[key] > 0 && Number.isFinite(compliant[key]) ?
        Math.abs(compliant[key] / baseline[key] - 1) <= 0.1 + Number.EPSILON : null);
    const met = target.includes(false) ? false : target.includes(null) ? null : true;
    const targetLabel = element("strong", "", met === null ? "target unavailable" : met ? "target met" : "target missed");
    targetLabel.dataset.met = String(met === true);
    note.append(`${percentile} ${signed} vs baseline · 10% p95 + p99 `, targetLabel);
  } else {
    note.textContent = "A baseline and compliant run are needed for comparison.";
  }
}

const canvas = element("canvas");
canvas.setAttribute("role", "img");
$("timeline").append(canvas);

function renderTimeline() {
  if (!state.data) return;
  const {audit} = state.data;
  const anchor = Date.parse(audit.at);
  const now = Number.isFinite(anchor) ? anchor : Date.now();
  const start = now - WINDOW_BUCKETS * BUCKET_MS;
  const buckets = Array(WINDOW_BUCKETS).fill(0);
  let grouped = 0;
  let untimed = 0;
  for (const event of audit.denied) {
    if (event.count > 1) {
      grouped += 1;
      continue;
    }
    const time = activityTime(event);
    if (!Number.isFinite(time)) {
      untimed += 1;
      continue;
    }
    if (time >= start && time <= now) {
      const index = Math.min(WINDOW_BUCKETS - 1, Math.floor((time - start) / BUCKET_MS));
      buckets[index] += 1;
    }
  }
  const windowTotal = buckets.reduce((sum, value) => sum + value, 0);
  $("timeline-range").textContent =
    `${amount.format(windowTotal)} timed denials · ${clock.format(start)}–${clock.format(now)} local time`;
  const note = $("timeline-grouped");
  note.hidden = grouped + untimed === 0;
  const omitted = [];
  if (grouped) omitted.push(`${grouped} grouped ${grouped === 1 ? "record" : "records"} without individual times`);
  if (untimed) omitted.push(`${untimed} ${untimed === 1 ? "record" : "records"} without a timestamp`);
  note.textContent = `${omitted.join(" and ")} shown only in the activity table.`;
  canvas.setAttribute("aria-label", `Timed admission denials per five-minute interval, beginning ${clock.format(start)}: ${buckets.join(", ")}`);

  const width = canvas.clientWidth;
  const height = canvas.clientHeight;
  if (!width || !height) return;
  const scale = window.devicePixelRatio || 1;
  canvas.width = Math.round(width * scale);
  canvas.height = Math.round(height * scale);
  const ctx = canvas.getContext("2d");
  const palette = getComputedStyle(document.documentElement);
  const gridColor = palette.getPropertyValue("--chart-grid").trim();
  const labelColor = palette.getPropertyValue("--muted").trim();
  const denialColor = palette.getPropertyValue("--red").trim();
  ctx.scale(scale, scale);
  const left = 29;
  const top = 11;
  const bottom = height - 24;
  const plotWidth = width - left - 8;
  const step = plotWidth / WINDOW_BUCKETS;
  const peak = Math.max(3, ...buckets);
  const increment = Math.ceil(peak / 3);
  const max = increment * 3;
  ctx.font = "11px -apple-system, BlinkMacSystemFont, sans-serif";

  for (let tick = 0; tick <= max; tick += increment) {
    const y = Math.round(bottom - tick / max * (bottom - top)) + .5;
    ctx.beginPath();
    ctx.strokeStyle = gridColor;
    ctx.moveTo(left, y);
    ctx.lineTo(width - 8, y);
    ctx.stroke();
    ctx.fillStyle = labelColor;
    ctx.textAlign = "right";
    ctx.fillText(String(tick), left - 8, y + 4);
  }

  buckets.forEach((count, index) => {
    if (count) {
      const barHeight = (bottom - top) * count / max;
      const barWidth = Math.min(step * .53, 28);
      const x = left + step * (index + .5) - barWidth / 2;
      const y = bottom - barHeight;
      ctx.fillStyle = denialColor;
      ctx.fillRect(x, y, barWidth, barHeight);
    }
    if (index % (width < 400 ? 3 : 2) === 0) {
      ctx.fillStyle = labelColor;
      ctx.textAlign = "center";
      ctx.fillText(clock.format(start + index * BUCKET_MS), left + step * (index + .5), height - 6);
    }
  });

  canvas.onpointermove = (event) => {
    const index = Math.floor((event.offsetX - left) / step);
    canvas.title = index >= 0 && index < buckets.length ?
      `${clock.format(start + index * BUCKET_MS)}–${clock.format(start + (index + 1) * BUCKET_MS)} · ${buckets[index]} timed denials` : "";
  };
}

let demoPhase;
function renderDemo() {
  const demo = state.data.demo;
  $("demo-progress").hidden = !demo;
  if (!demo) return;
  const phase = `${demo.step}:${demo.title}`;
  $("demo-progress").dataset.state = demo.state;
  $("demo-step").textContent = demo.state === "complete" ? `Step ${demo.step} complete` :
    demo.step ? `Step ${demo.step} of ${demo.total}` : "Starting";
  $("demo-title").textContent = demo.title;
  $("demo-detail").textContent = demo.detail;
  if (phase !== demoPhase && demo.view && !$("activity").contains(document.activeElement)) {
    state.view = demo.view;
    for (const button of document.querySelectorAll("[data-view]")) {
      button.setAttribute("aria-pressed", String(button.dataset.view === state.view));
    }
  }
  demoPhase = phase;
}

async function refresh() {
  if (state.loading) return;
  state.loading = true;
  $("refresh").setAttribute("aria-disabled", "true");
  try {
    const response = await fetch("/api/dashboard", {cache: "no-store"});
    if (!response.ok) throw new Error(`Dashboard request failed (${response.status})`);
    state.data = await response.json();
    state.stale = false;
    renderStatus();
    renderDemo();
    refreshActivity();
    renderBenchmark();
    renderTimeline();
  } catch {
    if (state.data) {
      state.stale = true;
      renderStatus();
      return;
    }
    $("source").classList.remove("live");
    $("source").lastElementChild.textContent = "Refresh failed";
    $("notice").hidden = false;
    $("notice").textContent = "Could not load dashboard data. Check the dashboard terminal and try Refresh.";
  } finally {
    $("refresh").setAttribute("aria-disabled", "false");
    state.loading = false;
  }
}

$("refresh").addEventListener("click", refresh);
$("search").addEventListener("input", () => state.data && renderActivity());
$("team").addEventListener("change", () => state.data && renderActivity());
for (const button of document.querySelectorAll("[data-view], [data-metric]")) {
  button.addEventListener("click", () => {
    for (const sibling of button.parentElement.querySelectorAll("button")) {
      sibling.setAttribute("aria-pressed", String(button === sibling));
    }
    if (button.dataset.view) {
      state.view = button.dataset.view;
      state.expanded = null;
      if (state.data) renderActivity();
    } else {
      state.metric = button.dataset.metric;
      if (state.data) renderBenchmark();
    }
  });
}
$("activity").addEventListener("focusout", () => {
  queueMicrotask(() => {
    if (state.activityPending) refreshActivity();
  });
});

// An older dashboard process may not yet serve the logo URL.
const brandMark = document.querySelector(".brand-mark");
const brandImage = brandMark.querySelector("img");
async function showBrand() {
  if (brandImage.naturalWidth > 0) {
    brandImage.hidden = false;
  } else {
    const backup = brandMark.querySelector("canvas");
    try {
      const bytes = Uint8Array.from(atob(backup.dataset.logoPng), (char) => char.charCodeAt(0));
      const bitmap = await createImageBitmap(new Blob([bytes], {type: "image/png"}));
      const scale = Math.min(backup.width / bitmap.width, backup.height / bitmap.height);
      const width = Math.round(bitmap.width * scale);
      const height = Math.round(bitmap.height * scale);
      backup.getContext("2d").drawImage(
        bitmap, (backup.width - width) / 2, (backup.height - height) / 2, width, height,
      );
      bitmap.close();
      backup.hidden = false;
    } catch {
      return;
    }
  }
  brandMark.hidden = false;
}
if (brandImage.complete) {
  showBrand();
} else {
  brandImage.addEventListener("load", showBrand, {once: true});
  brandImage.addEventListener("error", showBrand, {once: true});
}

const navigationLinks = [...document.querySelectorAll(".nav-link")];
const navigationSections = [...document.querySelectorAll("[data-section]")];
let requestedAnchor = location.hash;
let navigationFrame;

function updateNavigation() {
  const scrollLimit = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
  const scroll = window.scrollY;
  const sections = navigationSections.map((section) => ({
    hash: `#${section.id}`,
    top: section.getBoundingClientRect().top + scroll,
    margin: Number.parseFloat(getComputedStyle(section).scrollMarginTop) || 0,
  }));
  const target = sections.find((section) => section.hash === requestedAnchor);
  const destination = target ? Math.max(0, Math.min(target.top - target.margin, scrollLimit)) : -100;
  const atTarget = target && Math.abs(scroll - destination) <= 4;
  if (!atTarget) requestedAnchor = "";
  const nearBottom = scrollLimit > 4 && scroll >= scrollLimit - 4;
  const crossed = sections.filter((section) => section.top <= scroll + 128).at(-1);
  const current = atTarget ? target.hash : nearBottom ? sections.at(-1).hash : (crossed?.hash || "#overview");
  for (const link of navigationLinks) {
    const selected = link.hash === current;
    link.classList.toggle("selected", selected);
    if (selected) link.setAttribute("aria-current", "location");
    else link.removeAttribute("aria-current");
  }
}

function scheduleNavigationUpdate() {
  cancelAnimationFrame(navigationFrame);
  navigationFrame = requestAnimationFrame(updateNavigation);
}
for (const link of navigationLinks) {
  link.addEventListener("click", () => {
    requestedAnchor = link.hash;
    scheduleNavigationUpdate();
  });
}
window.addEventListener("scroll", scheduleNavigationUpdate, {passive: true});
window.addEventListener("resize", scheduleNavigationUpdate);
window.addEventListener("hashchange", () => {
  requestedAnchor = location.hash;
  scheduleNavigationUpdate();
});
updateNavigation();
new ResizeObserver(renderTimeline).observe($("timeline"));
async function poll() {
  await refresh();
  window.setTimeout(poll, state.data?.demo ? 2000 : 30000);
}
poll();
