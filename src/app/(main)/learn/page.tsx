"use client";

import { useState, useEffect } from "react";
import Link from "next/link";
import { createClient } from "@/lib/client";

interface Lesson {
    id: string;
    title: string;
    order_index: number;
    xp_reward: number;
}

interface Unit {
    id: string;
    title: string;
    description: string;
    cefr_level?: string;
    order_index: number;
    lessons: Lesson[];
}

interface LeaderboardUser {
    id: string;
    display_name: string;
    total_xp: number;
}

function getQuestProgressClass(percent: number) {
    if (percent >= 100) return "w-full";
    if (percent >= 90) return "w-[90%]";
    if (percent >= 80) return "w-[80%]";
    if (percent >= 70) return "w-[70%]";
    if (percent >= 60) return "w-[60%]";
    if (percent >= 50) return "w-1/2";
    if (percent >= 40) return "w-[40%]";
    if (percent >= 30) return "w-[30%]";
    if (percent >= 20) return "w-[20%]";
    if (percent >= 10) return "w-[10%]";
    return "w-[5%]";
}

export default function LearnPage() {
    const [units, setUnits] = useState<Unit[]>([]);
    const [loading, setLoading] = useState(true);
    const [userXp, setUserXp] = useState(0);
    const [streak, setStreak] = useState(0);
    const [hearts, setHearts] = useState(5);
    const [completedLessonIds, setCompletedLessonIds] = useState<Set<string>>(new Set());
    const [dailyXp, setDailyXp] = useState(0);
    const [dailyExercises, setDailyExercises] = useState(0);
    const [leaderboardUsers, setLeaderboardUsers] = useState<LeaderboardUser[]>([]);
    const [currentUserId, setCurrentUserId] = useState<string | null>(null);

    useEffect(() => {
        async function fetchData() {
            const supabase = createClient();

            const { data: unitRows, error: unitsError } = await supabase
                .from("units")
                .select("id, title, description, cefr_level, order_index")
                .eq("is_published", true)
                .order("order_index");

            if (unitsError) {
                console.error("Units query error:", unitsError);
            }

            if (unitRows) {
                const { data: lessonRows, error: lessonsError } = await supabase
                    .from("lessons")
                    .select("id, title, unit_id, order_index, xp_reward")
                    .eq("is_published", true)
                    .order("order_index");

                let fallbackLessons: Array<Lesson & { unit_id?: string }> = [];

                if (lessonsError || !lessonRows || lessonRows.length === 0) {
                    const { data: exerciseRows } = await supabase
                        .from("exercises")
                        .select("lesson_id")
                        .order("order_index");

                    const uniqueLessonIds = Array.from(new Set(
                        (exerciseRows || [])
                            .map((row) => row.lesson_id)
                            .filter((id): id is string => typeof id === "string")
                    ));

                    fallbackLessons = uniqueLessonIds.map((lessonId, index) => ({
                        id: lessonId,
                        title: `Bài tập ${index + 1}`,
                        order_index: index + 1,
                        xp_reward: 10,
                        unit_id: unitRows[index % unitRows.length]?.id,
                    }));
                }

                const sourceLessons = lessonRows && lessonRows.length > 0
                    ? lessonRows
                    : fallbackLessons;

                const sorted = unitRows.map((unit) => {
                    const unitLessons = sourceLessons
                        .filter((lesson) => lesson.unit_id === unit.id)
                        .sort((a, b) => a.order_index - b.order_index);

                    return { ...unit, lessons: unitLessons };
                });

                const assignedLessonIds = new Set(
                    sorted.flatMap((unit) => unit.lessons.map((lesson) => lesson.id))
                );

                if (assignedLessonIds.size === 0 && sorted.length > 0) {
                    sorted[0].lessons = sourceLessons;
                } else {
                    const unassignedLessons = sourceLessons.filter(
                        (lesson) => !assignedLessonIds.has(lesson.id)
                    );

                    if (unassignedLessons.length > 0 && sorted.length > 0) {
                        sorted[0].lessons = [...sorted[0].lessons, ...unassignedLessons];
                    }
                }

                setUnits(sorted);
            }

            const { data: authData } = await supabase.auth.getUser();
            const user = authData?.user;

            if (user) {
                setCurrentUserId(user.id);

                const { data: progressRows } = await supabase
                    .from("user_lesson_progress")
                    .select("lesson_id")
                    .eq("user_id", user.id)
                    .eq("status", "completed");

                const { data: exerciseRows } = await supabase
                    .from("exercises")
                    .select("id, lesson_id");

                const { data: exerciseProgressRows } = await supabase
                    .from("user_exercise_progress")
                    .select("exercise_id")
                    .eq("user_id", user.id);

                const completedIds = new Set(
                    (progressRows || [])
                        .map((progress) => progress.lesson_id)
                        .filter((lessonId): lessonId is string => typeof lessonId === "string")
                );
                const attemptedExerciseIds = new Set(
                    (exerciseProgressRows || [])
                        .map((progress) => progress.exercise_id)
                        .filter((exerciseId): exerciseId is string => typeof exerciseId === "string")
                );

                const exerciseIdsByLesson = new Map<string, string[]>();
                for (const exercise of exerciseRows || []) {
                    if (typeof exercise.lesson_id !== "string" || typeof exercise.id !== "string") continue;
                    const ids = exerciseIdsByLesson.get(exercise.lesson_id) || [];
                    ids.push(exercise.id);
                    exerciseIdsByLesson.set(exercise.lesson_id, ids);
                }

                for (const [lessonId, exerciseIds] of exerciseIdsByLesson) {
                    if (exerciseIds.length > 0 && exerciseIds.every((exerciseId) => attemptedExerciseIds.has(exerciseId))) {
                        completedIds.add(lessonId);
                    }
                }

                setCompletedLessonIds(completedIds);

                const { data: profile, error: profileError } = await supabase
                    .from("profiles")
                    .select("total_xp, current_streak")
                    .eq("id", user.id)
                    .single();

                if (profileError) {
                    console.log("Profiles query failed (schema mismatch?):", profileError);
                }

                if (profile) {
                    setUserXp(profile.total_xp || 0);
                    setStreak(profile.current_streak || 0);
                }

                const now = new Date();
                const today = [
                    now.getFullYear(),
                    String(now.getMonth() + 1).padStart(2, "0"),
                    String(now.getDate()).padStart(2, "0"),
                ].join("-");
                const { data: dailyActivity } = await supabase
                    .from("user_daily_activity")
                    .select("xp_earned, exercises_completed")
                    .eq("user_id", user.id)
                    .eq("activity_date", today)
                    .maybeSingle();

                setDailyXp(dailyActivity?.xp_earned || 0);
                setDailyExercises(dailyActivity?.exercises_completed || 0);

                const { data: leaderboardData } = await supabase.rpc("get_leaderboard");
                if (leaderboardData) {
                    setLeaderboardUsers(
                        (leaderboardData as Array<{
                            id: string;
                            display_name?: string;
                            total_xp?: number;
                        }>).slice(0, 3).map((row) => ({
                            id: row.id,
                            display_name: row.display_name || "Anonymous",
                            total_xp: row.total_xp || 0,
                        }))
                    );
                }

                const heartsResponse = await fetch("/api/gamification/hearts");
                if (heartsResponse.ok) {
                    const heartsData = await heartsResponse.json();
                    setHearts(heartsData.hearts);
                }
            }

            setLoading(false);
        }

        function handleHeartsUpdated(event: Event) {
            const customEvent = event as CustomEvent<number>;
            setHearts(customEvent.detail);
        }

        window.addEventListener("lingua-hearts-updated", handleHeartsUpdated);
        fetchData();
        return () => window.removeEventListener("lingua-hearts-updated", handleHeartsUpdated);
    }, []);

    // Loading skeleton
    if (loading) {
        return (
            <div className="flex gap-8">
                <div className="flex-1 max-w-2xl mx-auto px-4 py-8">
                    <div className="animate-pulse space-y-8">
                        <div className="h-20 bg-gray-200 dark:bg-[#2A2D35] rounded-2xl"></div>
                        {[1, 2, 3, 4].map((i) => (
                            <div key={i} className="flex justify-center">
                                <div className="w-16 h-16 bg-gray-200 dark:bg-[#2A2D35] rounded-full"></div>
                            </div>
                        ))}
                        <div className="h-20 bg-gray-200 dark:bg-[#2A2D35] rounded-2xl"></div>
                    </div>
                </div>
            </div>
        );
    }

    // Empty
    if (units.length === 0) {
        return (
            <div className="max-w-xl mx-auto px-4 py-16 text-center">
                <div className="text-6xl mb-4">📚</div>
                <h1 className="text-2xl font-bold text-[#1A1C1E] dark:text-white mb-2">No lessons yet</h1>
                <p className="text-[#75777F] mb-6">Check back soon for new content!</p>
                <Link href="/dashboard" className="text-[#3C83F6] hover:underline">Go to Dashboard</Link>
            </div>
        );
    }

    return (
        <div className="flex gap-6">
            {/* Main content */}
            <div className="flex-1 max-w-2xl mx-auto px-4 py-6">
                {/* Top stats bar */}
                <div className="flex items-center justify-end gap-5 mb-8 pr-2">
                    <div className="flex items-center gap-1.5">
                        <span className="text-lg">🔥</span>
                        <span className="font-bold text-[#1A1C1E] dark:text-gray-200">{streak || 12}</span>
                    </div>
                    <div className="flex items-center gap-1.5">
                        <span className="text-lg">⚡</span>
                        <span className="font-bold text-[#1A1C1E] dark:text-gray-200">{userXp || 0}</span>
                    </div>
                    <div className="flex items-center gap-1.5">
                        <span className="text-lg">❤️</span>
                        <span className="font-bold text-[#1A1C1E] dark:text-gray-200">{hearts}</span>
                    </div>
                    <div className="w-9 h-9 rounded-full bg-[#3C83F6]/10 dark:bg-[#3C83F6]/20 flex items-center justify-center">
                        <span className="text-sm">👤</span>
                    </div>
                </div>

                {/* Units */}
                {units.map((unit, unitIndex) => (
                    <div key={unit.id} className="mb-6">
                        {/* Unit Banner */}
                        <div className="relative bg-gradient-to-r from-green-400 to-green-500 rounded-2xl px-6 py-5 mb-8 shadow-md">
                            <div className="flex items-center justify-between">
                                <div>
                                    <h2 className="text-lg font-bold text-white">
                                        Unit {unitIndex + 1}: {unit.title}
                                    </h2>
                                    <p className="text-white/80 text-sm mt-0.5">{unit.description}</p>
                                </div>
                                <div className="w-10 h-10 rounded-full bg-white/20 flex items-center justify-center">
                                        {unit.lessons.length > 0 && unit.lessons.every((lesson) => completedLessonIds.has(lesson.id)) ? (
                                        <svg className="w-5 h-5 text-white" fill="currentColor" viewBox="0 0 20 20">
                                            <path fillRule="evenodd" d="M16.707 5.293a1 1 0 010 1.414l-8 8a1 1 0 01-1.414 0l-4-4a1 1 0 011.414-1.414L8 12.586l7.293-7.293a1 1 0 011.414 0z" clipRule="evenodd" />
                                        </svg>
                                    ) : (
                                        <span className="text-white text-lg">📖</span>
                                    )}
                                </div>
                            </div>
                        </div>

                        {/* Lesson Nodes - Zigzag Path */}
                        <div className="flex flex-col items-center py-2">
                            {unit.lessons.map((lesson, lessonIndex) => {
                                const isCheckpoint = lessonIndex === unit.lessons.length - 1 && unit.lessons.length > 2;
                                const isCompleted = completedLessonIds.has(lesson.id);

                                return (
                                    <div key={lesson.id} className="flex flex-col items-center">
                                        {/* Connector line */}
                                        {lessonIndex > 0 && (
                                            <div className="w-[3px] h-16 bg-gray-300 dark:bg-gray-600"></div>
                                        )}

                                        {/* Node */}
                                        <Link href={`/lesson/${lesson.id}`} className="group relative">
                                            {isCheckpoint ? (
                                                /* Trophy checkpoint node */
                                                <div className={`w-16 h-16 rounded-full border-[3px] shadow-lg flex items-center justify-center transition-all group-hover:scale-110 group-hover:shadow-xl cursor-pointer ${isCompleted ? "bg-green-500 border-green-600" : "bg-yellow-400 border-yellow-500"}`}>
                                                    {isCompleted ? (
                                                        <svg className="w-8 h-8 text-white" fill="currentColor" viewBox="0 0 20 20">
                                                            <path fillRule="evenodd" d="M16.707 5.293a1 1 0 010 1.414l-8 8a1 1 0 01-1.414 0l-4-4a1 1 0 011.414-1.414L8 12.586l7.293-7.293a1 1 0 011.414 0z" clipRule="evenodd" />
                                                        </svg>
                                                    ) : (
                                                        <span className="text-2xl">🏆</span>
                                                    )}
                                                </div>
                                            ) : (
                                                /* Star lesson node */
                                                <div className={`w-16 h-16 rounded-full border-b-4 shadow-lg flex items-center justify-center transition-all group-hover:scale-110 group-hover:shadow-xl cursor-pointer ${isCompleted ? "bg-blue-500 border-blue-600" : "bg-green-500 border-green-600"}`}>
                                                    {isCompleted ? (
                                                        <svg className="w-7 h-7 text-white" fill="currentColor" viewBox="0 0 20 20">
                                                            <path fillRule="evenodd" d="M16.707 5.293a1 1 0 010 1.414l-8 8a1 1 0 01-1.414 0l-4-4a1 1 0 011.414-1.414L8 12.586l7.293-7.293a1 1 0 011.414 0z" clipRule="evenodd" />
                                                        </svg>
                                                    ) : (
                                                        <svg className="w-7 h-7 text-white" fill="currentColor" viewBox="0 0 24 24">
                                                            <path d="M12 2l3.09 6.26L22 9.27l-5 4.87 1.18 6.88L12 17.77l-6.18 3.25L7 14.14 2 9.27l6.91-1.01L12 2z" />
                                                        </svg>
                                                    )}
                                                </div>
                                            )}

                                            {/* Hover tooltip */}
                                            <div className="absolute left-1/2 -translate-x-1/2 -bottom-9 opacity-0 group-hover:opacity-100 transition-opacity whitespace-nowrap pointer-events-none z-10">
                                                <span className="text-xs bg-gray-900 dark:bg-white text-white dark:text-gray-900 px-3 py-1.5 rounded-lg shadow-lg">
                                                    {isCompleted ? `✓ Đã hoàn thành — ${lesson.title}` : lesson.title}
                                                </span>
                                            </div>
                                        </Link>
                                    </div>
                                );
                            })}
                        </div>
                    </div>
                ))}
            </div>

            {/* Right Sidebar */}
            <div className="hidden xl:block w-72 flex-shrink-0 py-6 space-y-4">
                {/* Daily Quests Card */}
                <div className="bg-white dark:bg-[#1B1D24] border border-[#D4D6DB] dark:border-[#2E3039] rounded-2xl p-5">
                    <div className="flex items-center justify-between mb-4">
                        <h3 className="font-bold text-[#1A1C1E] dark:text-white">Daily Quests</h3>
                        <Link href="/dashboard" className="text-xs font-bold text-[#3C83F6] uppercase hover:underline">
                            View All
                        </Link>
                    </div>

                    {/* Quest 1 - Earn XP */}
                    <div className="flex items-center gap-3 mb-4">
                        <div className="w-10 h-10 rounded-full bg-[#D06A00]/10 flex items-center justify-center text-lg">
                            ⚡
                        </div>
                        <div className="flex-1">
                            <div className="flex justify-between items-center">
                                <span className="text-sm font-medium text-[#1A1C1E] dark:text-white">Earn 50 XP</span>
                                <span className="text-xs text-[#75777F]">{Math.min(dailyXp, 50)}/50</span>
                            </div>
                            <div className="h-2 bg-gray-200 dark:bg-[#2A2D35] rounded-full mt-1.5 overflow-hidden">
                                <div className={`h-full bg-[#D06A00] rounded-full ${getQuestProgressClass(Math.min(dailyXp / 50 * 100, 100))}`}></div>
                            </div>
                        </div>
                    </div>

                    {/* Quest 2 - Speak */}
                    <div className="flex items-center gap-3">
                        <div className="w-10 h-10 rounded-full bg-[#3C83F6]/10 flex items-center justify-center text-lg">
                            🗣️
                        </div>
                        <div className="flex-1">
                            <div className="flex justify-between items-center">
                                <span className="text-sm font-medium text-[#1A1C1E] dark:text-white">Speak 5 phrases</span>
                                <span className="text-xs text-[#75777F]">{Math.min(dailyExercises, 5)}/5</span>
                            </div>
                            <div className="h-2 bg-gray-200 dark:bg-[#2A2D35] rounded-full mt-1.5 overflow-hidden">
                                <div className={`h-full bg-[#3C83F6] rounded-full ${getQuestProgressClass(Math.min(dailyExercises / 5 * 100, 100))}`}></div>
                            </div>
                        </div>
                    </div>
                </div>

                {/* Leaderboard Snippet */}
                <div className="bg-white dark:bg-[#1B1D24] border border-[#D4D6DB] dark:border-[#2E3039] rounded-2xl p-5">
                    <h3 className="font-bold text-[#1A1C1E] dark:text-white mb-4">Silver League</h3>

                    <div className="space-y-3">
                        {leaderboardUsers.length === 0 ? (
                            <p className="text-sm text-[#75777F]">Chưa có dữ liệu xếp hạng.</p>
                        ) : (
                            leaderboardUsers.map((leaderboardUser) => {
                                const isCurrentUser = leaderboardUser.id === currentUserId;

                                return (
                                    <div
                                        key={leaderboardUser.id}
                                        className={`flex items-center gap-3 ${
                                            isCurrentUser
                                                ? "bg-[#3C83F6]/5 dark:bg-[#3C83F6]/10 -mx-2 px-2 py-2 rounded-xl"
                                                : ""
                                        }`}
                                    >
                                        <div className={`w-9 h-9 rounded-full flex items-center justify-center text-sm ${
                                            isCurrentUser
                                                ? "bg-[#3C83F6] text-white"
                                                : "bg-gray-200 dark:bg-[#2A2D35]"
                                        }`}>
                                            👤
                                        </div>
                                        <span className={`flex-1 text-sm ${
                                            isCurrentUser
                                                ? "font-bold text-[#3C83F6]"
                                                : "text-[#1A1C1E] dark:text-gray-300"
                                        }`}>
                                            {isCurrentUser ? "You" : leaderboardUser.display_name}
                                        </span>
                                        <span className="text-sm font-bold text-[#1A1C1E] dark:text-white">
                                            {leaderboardUser.total_xp} XP
                                        </span>
                                    </div>
                                );
                            })
                        )}
                    </div>
                </div>

            </div>
        </div>
    );
}
