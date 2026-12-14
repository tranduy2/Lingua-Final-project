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
Treat profanity and informal words as valid vocabulary when they are recognizable; explain their register.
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

interface TranslationResponse {
    responseStatus?: number;
    responseData?: {
        translatedText?: string;
    };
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

async function translateVietnameseWord(word: string): Promise<string | null> {
    if (!/[ăâđêôơưáàảãạấầẩẫậắằẳẵặéèẻẽẹếềểễệíìỉĩịóòỏõọốồổỗộớờởỡợúùủũụứừửữựýỳỷỹỵ]/i.test(word)) {
        return null;
    }

    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 4000);
    try {
        const response = await fetch(
            `https://api.mymemory.translated.net/get?q=${encodeURIComponent(word)}&langpair=vi%7Cen`,
            { signal: controller.signal }
        );
        if (!response.ok) return null;

        const payload: TranslationResponse = await response.json();
        const translatedWord = payload.responseData?.translatedText?.trim();
        if (
            payload.responseStatus !== 200 ||
            !translatedWord ||
            translatedWord.toLowerCase() === word.toLowerCase() ||
            !/^[\p{L}\p{M}]+(?:[\s'-][\p{L}\p{M}]+)*$/u.test(translatedWord)
        ) {
            return null;
        }

        return translatedWord;
    } catch (error) {
        console.warn("Vietnamese dictionary translation unavailable:", error);
        return null;
    } finally {
        clearTimeout(timeout);
    }
}

const KNOWN_ENTRIES: Record<string, DictionaryResponse> = {
    "hell": {
        exists: true,
        reliable: true,
        word: "hell",
        suggestion: null,
        phonetic: "/hel/",
        partOfSpeech: "noun",
        definition: "Địa ngục; cũng là từ cảm thán suồng sã trong một số ngữ cảnh.",
        example: "He believes that bad people go to hell.",
        exampleTranslation: "Anh ấy tin rằng người xấu sẽ xuống địa ngục.",
        synonyms: ["inferno", "underworld"],
    },
    "gà": {
        exists: true,
        reliable: true,
        word: "chicken",
        suggestion: null,
        phonetic: "/ˈtʃɪk.ɪn/",
        partOfSpeech: "noun",
        definition: "Con gà, một loài chim nuôi phổ biến để lấy thịt và trứng.",
        example: "The chicken is in the yard.",
        exampleTranslation: "Con gà đang ở trong sân.",
        synonyms: ["hen", "poultry"],
    },
    "con gà": {
        exists: true,
        reliable: true,
        word: "chicken",
        suggestion: null,
        phonetic: "/ˈtʃɪk.ɪn/",
        partOfSpeech: "noun",
        definition: "Con gà, một loài chim nuôi phổ biến để lấy thịt và trứng.",
        example: "The chicken is in the yard.",
        exampleTranslation: "Con gà đang ở trong sân.",
        synonyms: ["hen", "poultry"],
    },
    "tò mò": {
        exists: true,
        reliable: true,
        word: "curious",
        suggestion: null,
        phonetic: "/ˈkjʊr.i.əs/",
        partOfSpeech: "adjective",
        definition: "Tò mò, muốn biết hoặc tìm hiểu điều gì đó.",
        example: "The child is curious about the world.",
        exampleTranslation: "Đứa trẻ tò mò về thế giới xung quanh.",
        synonyms: ["inquisitive", "interested"],
    },
};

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

        const normalizedWord = word.trim().normalize("NFC");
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

        // Allow short phrases such as Vietnamese "tò mò", but reject punctuation.
        if (!/^[\p{L}\p{M}]+(?:[-'][\p{L}\p{M}]+)*(?:\s+[\p{L}\p{M}]+(?:[-'][\p{L}\p{M}]+)*)*$/u.test(normalizedWord)) {
            return NextResponse.json(
                { error: "Word not found", suggestion: null },
                { status: 404 }
            );
        }

        const knownEntry = KNOWN_ENTRIES[normalizedWord.toLowerCase()];
        if (knownEntry) {
            return NextResponse.json(knownEntry);
        }

        const vietnameseTranslation = await translateVietnameseWord(normalizedWord);
        const level = userLevel || "A1";
        const prompt = `The student's CEFR level is: ${level}
The word to explain is: "${normalizedWord}"
${vietnameseTranslation ? `The Vietnamese-to-English translation is "${vietnameseTranslation}". Explain this English word and use it in the "word" field.` : ""}
For non-English input, translate it to the best English equivalent before explaining it.
Reject random letters or unrecognizable input. Set exists=false and reliable=false for those cases.
For a recognizable misspelling, set suggestion to the likely correction.
Return only the JSON object matching the system schema.`;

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
                response_format: {
                    type: "json_schema",
                    json_schema: {
                        name: "dictionary_entry",
                        strict: true,
                        schema: {
                            type: "object",
                            properties: {
                                exists: { type: "boolean" },
                                reliable: { type: "boolean" },
                                word: { type: "string" },
                                suggestion: { type: ["string", "null"] },
                                phonetic: { type: "string" },
                                partOfSpeech: { type: "string" },
                                definition: { type: "string" },
                                example: { type: "string" },
                                exampleTranslation: { type: "string" },
                                synonyms: {
                                    type: "array",
                                    items: { type: "string" },
                                },
                            },
                            required: [
                                "exists",
                                "reliable",
                                "word",
                                "suggestion",
                                "phonetic",
                                "partOfSpeech",
                                "definition",
                                "example",
                                "exampleTranslation",
                                "synonyms",
                            ],
                            additionalProperties: false,
                        },
                    },
                },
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

        if (vietnameseTranslation) {
            parsed.word = vietnameseTranslation;
            parsed.exists = true;
            parsed.reliable = true;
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
