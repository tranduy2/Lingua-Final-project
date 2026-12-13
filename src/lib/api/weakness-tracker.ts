import { createClient } from "@/lib/client";

export async function logUserWeakness(
  userId: string,
  grammarRuleId: string | null,
  exerciseId: string
) {
  const supabase = createClient();
  const { error } = await supabase.rpc("record_user_weakness", {
    p_grammar_rule_id: grammarRuleId || null,
    p_exercise_id: exerciseId,
  });

  if (error) {
    console.error("Unable to record adaptive weakness:", error);
    throw error;
  }
}
