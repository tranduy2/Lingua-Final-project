import { NextResponse } from "next/server";

const SYSTEM_PROMPT = `You are an expert English teacher helping ESL students learn vocabulary. 
You explain vocabulary words tailored to the student's CEFR level.

IMPORTANT: The user may input a word in any language (e.g. Vietnamese, Chinese, etc.). 
If the input word is NOT in English, you MUST first translate it to the most appropriate English equivalent, 
and then explain that ENGLISH word. The "word" field in your response must ALWAYS be in English.

Level guidelines:
- A1/A2: Use very simple words, short explanations, and basic example sentences. Keep it beginner-friendly.
- B1/B2: Provide clear explanations with moderate complexity. Include useful collocations.
- C1/C2: Provide deeper nuances, idioms, formal/informal register differences, and complex examples.

Before explaining a word, determine whether it is a real, recognizable word or a reliable English equivalent.
Do not invent an English word or definition for random letters, malformed text, or words you cannot recognize.
For a common misspelling, set "suggestion" to the most likely correct word.

You MUST return ONLY a valid JSON object (no markdown, no extra text) with this EXACT structure:
{
  "exists": true,
  "reliable": true,
  "word": "string (the exact English word only when exists and reliable are true)",
  "suggestion": "string or null",
  "phonetic": "string (IPA format, e.g. /əˈpɒl.ə.dʒaɪz/)",
  "partOfSpeech": "string (e.g. noun, verb, adjective)",
  "definition": "string (Clear explanation in Vietnamese, tailored to the user's CEFR level)",
  "example": "string (An English example sentence suitable for the user's level)",
  "exampleTranslation": "string (Vietnamese translation of the example sentence)",
  "synonyms": ["string"] // Array of 2-3 English synonyms. Empty array if none exist.
}`;

interface DictionaryResponse {
    exists: boolean;
    reliable: boolean;
    word: string;
    suggestion?: string | null;
    phonetic: string;
    partOfSpeech: string;
    definition: string;
    example: string;
    exampleTranslation: string;
    synonyms: string[];
}

interface LmStudioChatCompletionResponse {
    choices?: Array<{
        message?: {
            content?: string | Array<{ type?: string; text?: string }>;
        };
    }>;
}

const LM_STUDIO_BASE_URL = process.env.LM_STUDIO_BASE_URL || "http://127.0.0.1:1234";
const LM_STUDIO_MODEL =
    process.env.LM_STUDIO_MODEL || "qwen2.5-coder-3b-instruct-q4_k_m";
const LM_STUDIO_API_KEY = process.env.LM_STUDIO_API_KEY || "lm-studio";

function extractAssistantText(payload: LmStudioChatCompletionResponse): string {
    const content = payload.choices?.[0]?.message?.content;

    if (typeof content === "string") {
        return content;
    }

    if (Array.isArray(content)) {
        return content
            .map((part) => part?.text || "")
            .join("")
            .trim();
    }

    return "";
}

async function verifyEnglishWord(word: string): Promise<"exists" | "misspelled" | "unknown"> {
    if (!/^[A-Za-z]+(?:[-'][A-Za-z]+)*$/.test(word)) return "unknown";

    try {
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), 2500);
        const response = await fetch(
            `https://api.dictionaryapi.dev/api/v2/entries/en/${encodeURIComponent(word.toLowerCase())}`,
            { signal: controller.signal }
        );
        clearTimeout(timeout);

        if (response.ok) return "exists";
        if (response.status === 404) return "misspelled";
        return "unknown";
    } catch {
        return "unknown";
    }
}

function getMisspellingSuggestion(word: string): string | null {
    const candidates = [
        "hello", "apple", "beautiful", "world", "love", "happy",
        "computer", "book", "school", "water", "house", "friend",
    ];

    function editDistance(a: string, b: string): number {
        const rows = Array.from({ length: b.length + 1 }, () =>
            Array(a.length + 1).fill(0) as number[]
        );
        for (let i = 0; i <= a.length; i++) rows[0][i] = i;
        for (let j = 0; j <= b.length; j++) rows[j][0] = j;
        for (let j = 1; j <= b.length; j++) {
            for (let i = 1; i <= a.length; i++) {
                rows[j][i] = Math.min(
                    rows[j][i - 1] + 1,
                    rows[j - 1][i] + 1,
                    rows[j - 1][i - 1] + (a[i - 1] === b[j - 1] ? 0 : 1)
                );
            }
        }
        return rows[b.length][a.length];
    }

    const normalized = word.toLowerCase();
    const matches = candidates
        .map((candidate) => ({ candidate, distance: editDistance(normalized, candidate) }))
        .filter((match) => match.distance === 1)
        .sort((a, b) => a.distance - b.distance);

    return matches[0]?.candidate || null;
}

export async function POST(request: Request) {
    try {
        const body = await request.json();
        const { word, userLevel } = body;

        if (typeof word !== "string") {
            return NextResponse.json(
                { error: "Missing 'word' field" },
                { status: 400 }
            );
        }

        const normalizedWord = word.trim();
        if (!normalizedWord) {
            return NextResponse.json(
                { error: "Please enter a word to look up." },
                { status: 400 }
            );
        }

        if (normalizedWord.length > 45) {
            return NextResponse.json(
                { error: "Word not found", suggestion: null },
                { status: 404 }
            );
        }

        // Require a single word. This allows English letters and common
        // Vietnamese/Unicode text, while rejecting scripts, punctuation, and phrases.
        if (!/^[\p{L}\p{M}]+(?:[-'][\p{L}\p{M}]+)*$/u.test(normalizedWord)) {
            return NextResponse.json(
                { error: "Word not found", suggestion: null },
                { status: 404 }
            );
        }

        const isAsciiWord = /^[A-Za-z]+(?:[-'][A-Za-z]+)*$/.test(normalizedWord);
        if (isAsciiWord) {
            const localSuggestion = getMisspellingSuggestion(normalizedWord);
            if (normalizedWord.toLowerCase() !== "hello" && localSuggestion) {
                return NextResponse.json(
                    {
                        error: "Did you mean this word?",
                        suggestion: localSuggestion,
                    },
                    { status: 422 }
                );
            }

            const verification = await verifyEnglishWord(normalizedWord);
            if (verification === "misspelled") {
                const suggestion = getMisspellingSuggestion(normalizedWord);
                return NextResponse.json(
                    {
                        error: suggestion ? "Did you mean this word?" : "Word not found",
                        suggestion,
                    },
                    { status: suggestion ? 422 : 404 }
                );
            }
        }

        const level = userLevel || "A1";
        const prompt = `${SYSTEM_PROMPT}

The student's CEFR level is: ${level}
The word to explain is: "${normalizedWord}"

If the word above is not in English (e.g. it's Vietnamese or another language), first translate it to the best English equivalent, then explain that English word.
Do not treat random letters as a real word.
Set exists=false and reliable=false for gibberish or unrecognizable input.
Set suggestion to a likely correction only for a recognizable misspelling.
Return ONLY the JSON object, nothing else. No markdown code blocks, no extra text.`;

        const endpoint = `${LM_STUDIO_BASE_URL.replace(/\/$/, "")}/v1/chat/completions`;
        const lmResponse = await fetch(endpoint, {
            method: "POST",
            headers: {
                "Content-Type": "application/json",
                Authorization: `Bearer ${LM_STUDIO_API_KEY}`,
            },
            body: JSON.stringify({
                model: LM_STUDIO_MODEL,
                messages: [
                    { role: "system", content: SYSTEM_PROMPT },
                    { role: "user", content: prompt },
                ],
                temperature: 0.2,
            }),
        });

        if (!lmResponse.ok) {
            const errText = await lmResponse.text();
            throw new Error(`LM Studio request failed: [${lmResponse.status}] ${errText}`);
        }

        const payload: LmStudioChatCompletionResponse = await lmResponse.json();
        const text = extractAssistantText(payload);

        if (!text) {
            throw new Error("LM Studio returned empty completion content");
        }

        // Extract JSON from response (may be wrapped in markdown code blocks)
        let jsonText = text;
        const jsonMatch = text.match(/```(?:json)?\s*([\s\S]*?)\s*```/);
        if (jsonMatch) {
            jsonText = jsonMatch[1];
        }

        let parsed: DictionaryResponse;
        try {
            parsed = JSON.parse(jsonText);
        } catch (parseError) {
            console.error("JSON parse error from LM Studio:", {
                text: jsonText.substring(0, 500),
                error: parseError instanceof Error ? parseError.message : String(parseError),
            });
            throw new Error(`Invalid JSON response from LM Studio: ${parseError instanceof Error ? parseError.message : String(parseError)}`);
        }

        // Validate structure
        if (
            typeof parsed.word !== "string" ||
            typeof parsed.definition !== "string"
        ) {
            throw new Error("Invalid response structure from AI");
        }

        if (typeof parsed.exists !== "boolean") {
            parsed.exists = true;
        }
        if (typeof parsed.reliable !== "boolean") {
            parsed.reliable = true;
        }

        if (!parsed.exists || !parsed.reliable) {
            const suggestion =
                typeof parsed.suggestion === "string" && parsed.suggestion.trim()
                    ? parsed.suggestion.trim()
                    : null;
            return NextResponse.json(
                {
                    error: suggestion ? "Did you mean this word?" : "Word not found",
                    suggestion,
                },
                { status: suggestion ? 422 : 404 }
            );
        }

        // Ensure synonyms is an array
        if (!Array.isArray(parsed.synonyms)) {
            parsed.synonyms = [];
        }

        return NextResponse.json(parsed);
    } catch (error) {
        const errorMessage = error instanceof Error ? error.message : String(error);
        console.error("LM Studio Dictionary API error:", {
            message: errorMessage,
            stack: error instanceof Error ? error.stack : undefined,
        });

        return NextResponse.json(
            {
                error: "Failed to look up word. Please try again.",
                details: process.env.NODE_ENV === "development" ? errorMessage : undefined,
            },
            { status: 500 }
        );
    }
}
