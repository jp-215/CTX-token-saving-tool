import json, random
random.seed(7)
statuses = ["open", "in_progress", "blocked", "done"]
people = ["dana", "lee", "priya", "sam", None]
tags = ["infra", "frontend", "api", "billing", "docs"]
tasks = []
for i in range(1, 201):
    t = {
        "id": i,
        "title": f"Task {i}: " + random.choice(["Set up CI pipeline", "Fix login redirect", "Add invoice export", "Write onboarding guide", "Migrate user table", "Tune search ranking"]),
        "status": random.choices(statuses, weights=[3, 2, 1, 6])[0],
        "assignee": random.choice(people),
        "tags": random.sample(tags, random.randint(0, 3)),
        "estimate_hours": random.choice([1, 2, 4, 8, 16]),
        "description": "Acceptance criteria and background notes for this task go here, usually two or three sentences of plain text.",
    }
    if i % 10 == 0:
        t["due"] = f"2027-01-{(i % 28) + 1:02d}"
    tasks.append(t)
doc = {"project": {"id": "p_81", "name": "Apollo", "owner": "dana"}, "tasks": tasks, "updated_at": "2026-12-20T18:04:00Z"}
json.dump(doc, open("sample.json", "w"), indent=2)
