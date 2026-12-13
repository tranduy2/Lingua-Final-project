"use client";

import { useState, useEffect } from "react";
import Link from "next/link";
import { createClient } from "@/lib/client";

interface WeaknessItem {
  id: string;
  error_count: number;
  last_tested_at: string;
  question: string | null;
  user_answer: string | null;
  correct_answer: string | null;
  review_note: string | null;
  feedback_source: "ai" | "rule";
  grammar_rule: {
    id: string;
    title: string;
    explanation: string;
    category: string;
  } | null;
}

export default function SmartReviewPage() {
  const [weaknesses, setWeaknesses] = useState<WeaknessItem[]>([]);
  const [loading, setLoading] = useState(true);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);
  const [expandedId, setExpandedId] = useState<string | null>(null);

  useEffect(() => {
    async function fetchWeaknesses() {
      const supabase = createClient();
      const { data: { user } } = await supabase.auth.getUser();

      if (!user) {
        setLoading(false);
        return;
      }

      const { data, error } = await supabase.rpc("get_adaptive_review");

      if (error) {
        console.error("Unable to load adaptive review:", error);
        setErrorMessage(error.message || "Unable to load adaptive review");
        setWeaknesses([]);
      } else if (Array.isArray(data)) {
        const normalized: WeaknessItem[] = data.map((item: any) => ({
          id: item.id,
          error_count: item.error_count,
          last_tested_at: item.last_tested_at,
          question: item.question || null,
          user_answer: item.user_answer || null,
          correct_answer: item.correct_answer || null,
          review_note: item.review_note || null,
          feedback_source: item.feedback_source === "ai" ? "ai" : "rule",
          grammar_rule: {
            id: item.grammar_rule_id,
            title: item.title,
            explanation: item.explanation,
            category: item.category,
          },
        }));
        setWeaknesses(normalized);
      }

      setLoading(false);
    }

    fetchWeaknesses();
  }, []);

  if (loading) {
    return (
      <div className="max-w-2xl mx-auto px-4 py-8">
        <div className="animate-pulse space-y-4">
          <div className="h-8 bg-muted rounded w-48"></div>
          <div className="h-4 bg-muted rounded w-64"></div>
          {[1, 2, 3].map((i) => (
            <div key={i} className="h-24 bg-muted rounded-xl"></div>
          ))}
        </div>
      </div>
    );
  }

  return (
    <div className="max-w-2xl mx-auto px-4 py-8">
      <div className="flex items-center gap-3 mb-2">
        <span className="text-3xl">🧠</span>
        <h1 className="text-2xl font-bold text-foreground">Smart Review</h1>
      </div>
      <p className="text-muted-foreground mb-8">
        Focus on the grammar rules you struggle with the most.
      </p>

      {errorMessage ? (
        <div className="rounded-xl border border-destructive/30 bg-destructive/10 p-4 text-sm text-destructive">
          {errorMessage}
        </div>
      ) : weaknesses.length === 0 ? (
        <div className="text-center py-16">
          <div className="text-6xl mb-4">✨</div>
          <h2 className="text-xl font-bold text-foreground mb-2">No weaknesses found!</h2>
          <p className="text-muted-foreground mb-6">
            Complete some lessons first. Wrong answers will appear here for review.
          </p>
          <Link
            href="/learn"
            className="inline-block px-6 py-3 bg-primary text-primary-foreground rounded-xl font-medium hover:opacity-90"
          >
            Go to Lessons
          </Link>
        </div>
      ) : (
        <div className="space-y-3">
          {weaknesses.map((item) => {
            const rule = item.grammar_rule;
            if (!rule) return null;
            const isExpanded = expandedId === item.id;
            const severity =
              item.error_count >= 5 ? "high" : item.error_count >= 3 ? "medium" : "low";

            return (
              <div
                key={item.id}
                className="bg-card border border-border rounded-xl overflow-hidden"
              >
                {/* Header - clickable */}
                <button
                  onClick={() => setExpandedId(isExpanded ? null : item.id)}
                  className="w-full p-4 text-left flex items-center gap-4 hover:bg-muted/30 transition-colors"
                >
                  {/* Severity indicator */}
                  <div
                    className={`w-2 h-12 rounded-full flex-shrink-0 ${
                      severity === "high"
                        ? "bg-red-500"
                        : severity === "medium"
                        ? "bg-yellow-500"
                        : "bg-[#3C83F6]"
                    }`}
                  ></div>

                  <div className="flex-1 min-w-0">
                    <h3 className="font-semibold text-foreground">{rule.title}</h3>
                    <div className="flex items-center gap-3 mt-1">
                      <span className="text-xs px-2 py-0.5 bg-muted text-muted-foreground rounded capitalize">
                        {rule.category}
                      </span>
                      <span
                        className={`text-xs font-medium ${
                          severity === "high"
                            ? "text-red-500"
                            : severity === "medium"
                            ? "text-yellow-600 dark:text-yellow-400"
                            : "text-[#3C83F6]"
                        }`}
                      >
                        {item.error_count} error{item.error_count > 1 ? "s" : ""}
                      </span>
                    </div>
                  </div>

                  <span className="text-muted-foreground text-lg flex-shrink-0">
                    {isExpanded ? "▲" : "▼"}
                  </span>
                </button>

                {/* Expanded content */}
                {isExpanded && (
                  <div className="px-4 pb-4 ml-6 border-t border-border">
                    <div className="pt-4">
                      <p className="text-xs font-medium text-muted-foreground mb-1">
                        📖 Quy tắc cần ôn
                      </p>
                      <p className="text-sm text-foreground leading-relaxed">
                        {rule.explanation}
                      </p>
                      {item.question && (
                        <div className="mt-4 space-y-3 rounded-lg bg-muted/40 p-3">
                          <div>
                            <p className="text-xs font-medium text-muted-foreground mb-1">Câu hỏi</p>
                            <p className="text-sm text-foreground">{item.question}</p>
                          </div>
                          <div>
                            <p className="text-xs font-medium text-red-500 mb-1">Câu trả lời của bạn</p>
                            <p className="text-sm text-foreground">{item.user_answer || "(để trống)"}</p>
                          </div>
                          <div>
                            <p className="text-xs font-medium text-green-600 dark:text-green-400 mb-1">Đáp án đúng</p>
                            <p className="text-sm text-foreground">{item.correct_answer || "Chưa có đáp án lưu lại"}</p>
                          </div>
                        </div>
                      )}
                      {item.review_note && (
                        <div className="mt-3 border-l-2 border-[#3C83F6] pl-3">
                          <p className="text-xs font-medium text-muted-foreground mb-1">
                            {item.feedback_source === "ai" ? "Nhận xét từ AI khi chấm" : "Gợi ý sửa"}
                          </p>
                          <p className="text-sm text-foreground leading-relaxed">{item.review_note}</p>
                        </div>
                      )}
                      <p className="text-xs text-muted-foreground mt-3">
                        Làm sai gần nhất: {" "}
                        {new Date(item.last_tested_at).toLocaleDateString("en-US", {
                          month: "short",
                          day: "numeric",
                          year: "numeric",
                        })}
                      </p>
                    </div>
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}
