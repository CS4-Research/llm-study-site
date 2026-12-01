/* Board state shared by the page and its regression checks. */
const assignmentBoard = (() => {
  function state(task, now = Date.now()) {
    const due = Date.parse(task.due_at);
    const review = Date.parse(task.review_at || task.due_at);
    return { pastDue: now > due, reviewOpen: now >= review, archived: Boolean(task.archived_at) };
  }

  function phaseLabel({ pastDue, reviewOpen, archived }) {
    if (archived) return '已归档';
    if (!pastDue) return reviewOpen ? '提交中 · 互评已开放' : '提交中';
    return reviewOpen ? '已截止 · 互评开放' : '已截止';
  }

  function receipt(versions, status) {
    if (!versions.length) return status.pastDue ? '未交' : '待提交';
    const date = (row) => row.late ? '迟交' : '准时';
    return '首次' + date(versions.at(-1)) + ' · 最新版' + date(versions[0]);
  }

  function memberSummary(roster, versions) {
    const byOwner = new Map();
    for (const version of versions) {
      if (!byOwner.has(version.owner)) byOwner.set(version.owner, []);
      byOwner.get(version.owner).push(version);
    }
    return roster.map(person => {
      const own = byOwner.get(person.user_id) || [];
      return { ...person, first: own.at(-1), latest: own[0] };
    });
  }

  function grouped(tasks, now = Date.now()) {
    const current = [], history = [];
    for (const task of tasks) {
      const status = state(task, now);
      (status.pastDue || status.archived ? history : current).push(task);
    }
    current.sort((a, b) => Date.parse(a.due_at) - Date.parse(b.due_at));
    history.sort((a, b) => Date.parse(b.due_at) - Date.parse(a.due_at));
    return { current, history };
  }

  function chinaInput(iso) {
    // datetime-local has no time zone. The editor always reads and writes Beijing time.
    return new Date(Date.parse(iso) + 8 * 60 * 60 * 1000).toISOString().slice(0, 16);
  }

  return { state, phaseLabel, receipt, memberSummary, grouped, chinaInput };
})();
