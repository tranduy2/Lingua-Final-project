import { createClient } from "@/lib/client";


export async function saveXpToProfile(
    lessonId: string,
    xpEarned: number
) {
    const response = await fetch(
        "/api/gamification/complete-lesson",
        {
            method: "POST",
            headers: {
                "Content-Type": "application/json",
            },
            body: JSON.stringify({
                lessonId,
                xpEarned,
            }),
        }
    );

    const result = await response.json();

    if (!response.ok) {
        const details = result.details ? `: ${result.details}` : "";
        throw new Error(
            (result.error || "Unable to save XP") + details
        );
    }

    return result;
}


/**
 * Returns XP thresholds for a given level.
 */
export function getLevelInfo(totalXp: number) {
    const levels = [
        { level: "A1", minXp: 0, maxXp: 200 },
        { level: "A2", minXp: 200, maxXp: 500 },
        { level: "B1", minXp: 500, maxXp: 1000 },
        { level: "B2", minXp: 1000, maxXp: 2000 },
        { level: "C1", minXp: 2000, maxXp: 4000 },
        { level: "C2", minXp: 4000, maxXp: 10000 },
    ];

    let current = levels[0];
    for (const l of levels) {
        if (totalXp >= l.minXp) current = l;
    }

    const xpInLevel = totalXp - current.minXp;
    const xpNeeded = current.maxXp - current.minXp;
    const progress = Math.min((xpInLevel / xpNeeded) * 100, 100);

    return { level: current.level, xpInLevel, xpNeeded, progress };
}
