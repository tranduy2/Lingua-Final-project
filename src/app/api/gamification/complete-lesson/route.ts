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
            xpEarned < 0 ||
            xpEarned > 10000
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
                xpEarned: completed.xpEarned,
                alreadyAwarded: Boolean(completed.alreadyAwarded),
            });
        }

        return NextResponse.json(
            {
                error: "Unable to complete lesson",
                details: rpcError?.message || "complete_lesson RPC unavailable",
            },
            { status: 500 }
        );

    } catch (error) {
        console.error("Complete lesson API error:", error);
        return NextResponse.json({ error: "Internal server error" }, { status: 500 });
    }
}
