// What was blocked on a page, by list (#295): Chrome says which rules matched, and each list's
// rules have numbers of their own (`ranges` from `convertLists`). Exceptions and the person's own
// rules allow, so they aren't counted.

export function blockedOnPage(matched, ranges) {
  const out = { total: 0, easylist: 0, easyprivacy: 0 };
  for (const { rule } of matched) {
    for (const [list, [, last, firstBlock]] of Object.entries(ranges || {})) {
      if (rule.ruleId >= firstBlock && rule.ruleId <= last) {
        out[list] = (out[list] || 0) + 1;
        out.total += 1;
      }
    }
  }
  return out;
}
