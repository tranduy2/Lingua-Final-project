import { createClient } from "@/lib/client";

export async function logUserWeakness(
  userId: string,
  grammarRuleId: string | null,
  exerciseId: string,
  details: {
    question: string;
    userAnswer: string;
    correctAnswer: string;
    reviewNote: string;
    feedbackSource: "ai" | "rule";
  }
) {
  const supabase = createClient();
  const { error } = await supabase.rpc("record_user_weakness", {
    p_grammar_rule_id: grammarRuleId || null,
    p_exercise_id: exerciseId,
    p_question: details.question,
    p_user_answer: details.userAnswer,
    p_correct_answer: details.correctAnswer,
    p_review_note: details.reviewNote,
    p_feedback_source: details.feedbackSource,
  });

  if (error) {
    console.error("Unable to record adaptive weakness:", error);
    throw error;
  }
}
