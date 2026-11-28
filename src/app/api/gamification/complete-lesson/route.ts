import { NextResponse } from "next/server";
import { createClient as createUserClient } from "@/lib/server";

export async function POST(request: Request) {
    try {
        const userClient = await createUserClient();
        const {
            data: { user },
            error: authError,
        } = await userClient.auth.getUser();

        if (authError || !user) {
            return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
        }

        const body = await request.json();
        const { lessonId, xpEarned } = body;

        if (
            typeof lessonId !== "string" ||
            !lessonId ||
            !Number.isInteger(xpEarned) ||
            xpEarned < 0
        ) {
            return NextResponse.json(
                { error: "Invalid lesson or XP value" },
                { status: 400 }
            );
        }

        const { data: completed, error: rpcError } = await userClient.rpc(
            "complete_lesson",
            {
                p_lesson_id: lessonId,
                p_xp_amount: xpEarned,
            }
        );

        if (!rpcError && completed) {
            return NextResponse.json({
                success: true,
                totalXp: completed.totalXp,
                currentStreak: completed.currentStreak,
            });
        }

        console.warn("Complete lesson RPC unavailable; using fallback:", rpcError?.message);

        const { data: profile, error: profileError } = await userClient
            .from("profiles")
            .select("total_xp, current_streak, longest_streak, last_activity_date")
            .eq("id", user.id)
            .maybeSingle();

        if (profileError) {
            return NextResponse.json(
                {
                    error: "Unable to load profile XP",
                    details: profileError.message,
                    rpcError: rpcError?.message,
                },
                { status: 500 }
            );
        }

        const today = new Date().toISOString().slice(0, 10);
        let nextStreak = 1;

        if (profile?.last_activity_date) {
            const lastActivity = profile.last_activity_date;
            const yesterday = new Date();
            yesterday.setUTCDate(yesterday.getUTCDate() - 1);
            const yesterdayText = yesterday.toISOString().slice(0, 10);

            if (lastActivity === today) {
                nextStreak = Math.max(1, profile.current_streak || 1);
            } else if (lastActivity === yesterdayText) {
                nextStreak = (profile.current_streak || 0) + 1;
            }
        }

        const nextXp = (profile?.total_xp || 0) + xpEarned;
        const longestStreak = Math.max(profile?.longest_streak || 0, nextStreak);

        const profileValues = {
            id: user.id,
            email: user.email || null,
            total_xp: nextXp,
            current_streak: nextStreak,
            longest_streak: longestStreak,
            last_activity_date: today,
            updated_at: new Date().toISOString(),
        };

        const { error: profileSaveError } = profile
            ? await userClient.from("profiles").update(profileValues).eq("id", user.id)
            : await userClient.from("profiles").insert(profileValues);

        if (profileSaveError) {
            return NextResponse.json(
                { error: "Unable to save lesson XP", details: profileSaveError.message },
                { status: 500 }
            );
        }

        const { error: progressError } = await userClient
            .from("user_lesson_progress")
            .upsert(
                {
                    user_id: user.id,
                    lesson_id: lessonId,
                    status: "completed",
                    score: xpEarned,
                    attempts: 1,
                    completed_at: new Date().toISOString(),
                    last_attempt_at: new Date().toISOString(),
                },
                { onConflict: "user_id,lesson_id" }
            );

        if (progressError) {
            console.warn("Lesson progress update warning:", progressError);
        }

        return NextResponse.json({
            success: true,
            totalXp: nextXp,
            currentStreak: nextStreak,
        });
    } catch (error) {
        console.error("Complete lesson API error:", error);
        return NextResponse.json({ error: "Internal server error" }, { status: 500 });
    }
}
