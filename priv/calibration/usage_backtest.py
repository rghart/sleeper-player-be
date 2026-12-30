"""How often the buy and sell flags (Intel.UsageSignals) were right.

For every week 4-14 since 2020, flags each running back, receiver and tight end
the way the module does, then looks at his next four games. `peers` is what
players with the same recent points but no gap went on to score, which is the
fair comparison: any hot or cold streak fades some by itself.

    python3 usage_backtest.py DIR

DIR holds ffopportunity's ep_weekly_{2020..2026}.csv (see
SleeperPlayerApi.Client.Nflverse for where they come from). Needs pandas.
Points are full PPR, as the file scores them.
"""
import sys

import pandas as pd

WINDOW, MIN_GAMES, MAX_WEEKS_SINCE = 4, 3, 2
GAP = {"QB": 4.0, "RB": 3.0, "WR": 3.0, "TE": 3.0}
MIN_WORKLOAD = {"QB": 14.0, "RB": 9.0, "WR": 9.0, "TE": 9.0}
SEASONS = range(2020, 2027)

columns = ["season", "week", "player_id", "position", "pass_attempt",
           "total_fantasy_points", "total_fantasy_points_exp"]
weeks = pd.concat(pd.read_csv(f"{sys.argv[1]}/ep_weekly_{s}.csv", usecols=columns) for s in SEASONS)
weeks = weeks[weeks.position.isin(GAP)].rename(
    columns={"total_fantasy_points": "points", "total_fantasy_points_exp": "expected"})
# A quarterback's garbage-time snap is not a start.
weeks = weeks[(weeks.position != "QB") | (weeks.pass_attempt >= 10)].sort_values("week")

samples = []
for season, played in weeks.groupby("season"):
    for week in range(4, 15):
        before, later = played[played.week <= week], played[played.week > week]
        recent = before[before.groupby("player_id").cumcount(ascending=False) < WINDOW]
        ahead = later[later.groupby("player_id").cumcount() < WINDOW]
        row = recent.groupby("player_id").agg(
            position=("position", "first"), games=("points", "size"), last=("week", "max"),
            points=("points", "mean"), expected=("expected", "mean"))
        row = row.join(ahead.groupby("player_id").agg(after=("points", "mean"), n=("points", "size")))
        row = row[(row.games >= MIN_GAMES) & (row.n >= MIN_GAMES) & (week - row["last"] <= MAX_WEEKS_SINCE)]
        samples.append(row.assign(season=season))
s = pd.concat(samples)
s["gap"] = s.points - s.expected
s["bucket"] = (s.points // 2).astype(int)
gap, workload = s.position.map(GAP), s.position.map(MIN_WORKLOAD)
flags = {"buy": s[(s.gap <= -gap) & (s.expected >= workload)],
         "sell": s[(s.gap >= gap) & (s.points >= workload)]}

for label, positions in (("RB/WR/TE", ["RB", "WR", "TE"]), ("QB", ["QB"])):
    pool = s[s.position.isin(positions)]
    level = pool[pool.gap.abs() < 1.5].groupby("bucket").after.mean()
    print(f"{label}: next four games against recent points r={pool.points.corr(pool.after):.3f}, "
          f"against expected r={pool.expected.corr(pool.after):.3f} ({len(pool)} samples)")
    for name, flagged in flags.items():
        f = flagged[flagged.position.isin(positions)]
        right = f.after > f.points if name == "buy" else f.after < f.points
        by_season = ", ".join(f"{y} {v:.0%}" for y, v in right.groupby(f.season).mean().items())
        print(f"  {name}: {len(f)} flags, {f.points.mean():.1f} before, {f.after.mean():.1f} after, "
              f"peers {f.bucket.map(level).mean():.1f}, right {right.mean():.0%} ({by_season})")
