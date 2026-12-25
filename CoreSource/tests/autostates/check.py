"""Python twin of QoLAutoStates.indicesToDelete (QoLAutoBackup.swift): keep them the same.
Plays 2 hours a day for 60 days (an auto save every 2 minutes, 50 kept) and checks what's left."""
RECENT, KEEP = 15, 50

def to_delete(dates, keep, now):
    left, deleted = list(range(len(dates))), []
    while len(left) > max(keep, 0):
        position, smallest = 0, float("inf")
        for i in range(1, max(len(left) - RECENT, 1)):
            gap = dates[left[i + 1]] - dates[left[i - 1]]
            age = max(now - dates[left[i]], 1)
            if gap / age < smallest:
                smallest, position = gap / age, i
        deleted.append(left.pop(position))
    return deleted

DAY, states = 86400, []
for day in range(60):
    for n in range(60):
        now = day * DAY + n * 120
        gone = set(to_delete(states, KEEP - 1, now)) if len(states) >= KEEP else set()
        states = [s for i, s in enumerate(states) if i not in gone] + [now]
        assert len(states) <= KEEP and states == sorted(states)
        full = day * 60 + n + 1
        want = [now - k * 120 for k in range(min(RECENT, n + 1))]
        assert states[-len(want):] == want[::-1], "the newest ones must stay"
        if full >= KEEP: assert len(states) == KEEP
ages = [now - s for s in states]
def count(a, b): return sum(a <= x < b for x in ages)
print("today", count(0, DAY // 2), "| yesterday", count(DAY // 2, 1.5 * DAY), "| 2-7 days", count(1.5 * DAY, 7.5 * DAY),
      "| 1-4 weeks", count(7.5 * DAY, 28 * DAY), "| older", count(28 * DAY, 1e9))
assert count(DAY // 2, 1.5 * DAY) >= 1 and count(1.5 * DAY, 7.5 * DAY) >= 3 and count(7.5 * DAY, 28 * DAY) >= 3
# few states (non-member limit 3), equal dates, a clock set back
assert to_delete([1, 2, 3], 2, 3) == [0]
assert len(to_delete([5] * 60, 49, 5)) == 11
assert len(to_delete(list(range(100, 160)), 49, 50)) == 11
print("all checks pass")
