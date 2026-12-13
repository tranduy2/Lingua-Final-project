import { NextResponse } from "next/server";
import { createClient } from "@/lib/server";

interface DiffItem {
    word: string;
    status: "correct" | "incorrect" | "missing";
}

interface AIResponse {
    isCorrect: boolean;
    feedback: string;
    diff: DiffItem[];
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
const MAX_REQUEST_BYTES = 16 * 1024;
const MAX_AI_RESPONSE_BYTES = 16 * 1024;
const AI_TIMEOUT_MS = 15_000;

async function readLimitedText(stream: ReadableStream<Uint8Array>, limit: number) {
    const reader = stream.getReader();
    const chunks: Uint8Array[] = [];
    let totalBytes = 0;

    while (true) {
        const { done, value } = await reader.read();
        if (done) break;

        totalBytes += value.byteLength;
        if (totalBytes > limit) {
            await reader.cancel();
            throw new RangeError("Payload too large");
        }
        chunks.push(value);
    }

    const bytes = new Uint8Array(totalBytes);
    let offset = 0;
    for (const chunk of chunks) {
        bytes.set(chunk, offset);
        offset += chunk.byteLength;
    }
    return new TextDecoder().decode(bytes);
}

function boundedString(value: unknown, field: string, maxLength: number, required = false) {
    if (value === undefined || value === null) {
        if (required) throw new TypeError(`${field} is required`);
        return "";
    }
    if (typeof value !== "string") throw new TypeError(`${field} must be a string`);

    const normalized = value.trim();
    if (required && !normalized) throw new TypeError(`${field} is required`);
    if (normalized.length > maxLength) throw new RangeError(`${field} is too long`);
    return normalized;
}

const SYSTEM_PROMPT = `You are a friendly, encouraging English teacher evaluating an ESL student's answer.

Rules:
- Tolerate very minor typos (e.g., "recieve" vs "receive") and still mark as correct.
- Catch actual grammar mistakes, wrong vocabulary, or missing words.
- If a grammar rule explanation is provided, reference it in your feedback.
- Provide feedback in Vietnamese (1-2 sentences). Be encouraging even when the answer is wrong.

You MUST return ONLY a valid JSON object (no markdown, no extra text) with this EXACT structure:
{
  "isCorrect": boolean,
  "feedback": "string (Vietnamese, 1-2 sentences)",
  "diff": [
    { "word": "string", "status": "correct" | "incorrect" | "missing" }
  ]
}

Diff logic:
- "correct": The word matches the correct answer.
- "incorrect": The user wrote a wrong word (show the user's wrong word).
- "missing": A word from the correct answer that the user left out.

Build the diff by comparing the user's answer against the correct answer word by word.`;

function fallbackCheck(
    userAnswer: string,
    correctAnswer: string
): AIResponse {
    const correct =
        userAnswer.toLowerCase().trim() === correctAnswer.toLowerCase().trim();

    const correctWords = correctAnswer.split(" ");
    const userWords = userAnswer.split(" ");

    const diff: DiffItem[] = [];
    const maxLen = Math.max(correctWords.length, userWords.length);

    for (let i = 0; i < maxLen; i++) {
        if (i >= userWords.length) {
            diff.push({ word: correctWords[i], status: "missing" });
        } else if (i >= correctWords.length) {
            diff.push({ word: userWords[i], status: "incorrect" });
        } else if (
            userWords[i].toLowerCase() === correctWords[i].toLowerCase()
        ) {
            diff.push({ word: userWords[i], status: "correct" });
        } else {
            diff.push({ word: userWords[i], status: "incorrect" });
            diff.push({ word: correctWords[i], status: "missing" });
        }
    }

    return {
        isCorrect: correct,
        feedback: correct
            ? "Tuyệt vời! Câu trả lời chính xác! 🎉"
            : `Chưa đúng rồi. Đáp án đúng là "${correctAnswer}".`,
        diff,
    };
}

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

async function callLmStudio(messages: Array<{ role: "system" | "user"; content: string }>) {
    const endpoint = `${LM_STUDIO_BASE_URL.replace(/\/$/, "")}/v1/chat/completions`;

    const response = await fetch(endpoint, {
        method: "POST",
        headers: {
            "Content-Type": "application/json",
            Authorization: `Bearer ${LM_STUDIO_API_KEY}`,
        },
        body: JSON.stringify({
            model: LM_STUDIO_MODEL,
            messages,
            temperature: 0.2,
        }),
        signal: AbortSignal.timeout(AI_TIMEOUT_MS),
    });

    if (!response.ok) {
        throw new Error(`LM Studio request failed: [${response.status}]`);
    }

    if (!response.body) throw new Error("LM Studio returned an empty response");
    const responseText = await readLimitedText(response.body, MAX_AI_RESPONSE_BYTES);
    const payload: LmStudioChatCompletionResponse = JSON.parse(responseText);
    const text = extractAssistantText(payload);

    if (!text) {
        throw new Error("LM Studio returned empty completion content");
    }

    return text;
}

export async function POST(request: Request) {
    let userAnswer = "";
    let correctAnswer = "";

    try {
        const supabase = await createClient();
        const {
            data: { user },
            error: authError,
        } = await supabase.auth.getUser();

        if (authError || !user) {
            return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
        }

        const contentLength = Number(request.headers.get("content-length") || 0);
        if (contentLength > MAX_REQUEST_BYTES) {
            return NextResponse.json({ error: "Request body too large" }, { status: 413 });
        }

        if (!request.headers.get("content-type")?.includes("application/json")) {
            return NextResponse.json(
                { error: "Content-Type must be application/json" },
                { status: 415 }
            );
        }

        let body: unknown;
        try {
            if (!request.body) throw new TypeError("Request body is required");
            body = JSON.parse(await readLimitedText(request.body, MAX_REQUEST_BYTES));
        } catch (error) {
            const tooLarge = error instanceof RangeError;
            return NextResponse.json(
                { error: tooLarge ? "Request body too large" : "Invalid JSON request body" },
                { status: tooLarge ? 413 : 400 }
            );
        }

        if (!body || typeof body !== "object" || Array.isArray(body)) {
            return NextResponse.json({ error: "Invalid request body" }, { status: 400 });
        }

        const input = body as Record<string, unknown>;
        try {
            userAnswer = boundedString(input.userAnswer, "userAnswer", 1000, true);
            correctAnswer = boundedString(input.correctAnswer, "correctAnswer", 1000, true);
        } catch (error) {
            return NextResponse.json(
                { error: error instanceof Error ? error.message : "Invalid answer fields" },
                { status: 400 }
            );
        }

        let question: string;
        let grammarRuleExplanation: string;
        try {
            question = boundedString(input.question, "question", 2000);
            grammarRuleExplanation = boundedString(input.grammarRuleExplanation, "grammarRuleExplanation", 3000);
        } catch (error) {
            return NextResponse.json(
                { error: error instanceof Error ? error.message : "Invalid context fields" },
                { status: 400 }
            );
        }

        const prompt = `${SYSTEM_PROMPT}

Question: "${question || "N/A"}"
User's Answer: "${userAnswer}"
Correct Answer: "${correctAnswer}"
${grammarRuleExplanation ? `Grammar Rule: "${grammarRuleExplanation}"` : ""}

Evaluate the user's answer. Return ONLY the JSON object, nothing else. No markdown code blocks, no extra text.`;

    const text = await callLmStudio([
        { role: "system", content: SYSTEM_PROMPT },
        { role: "user", content: prompt },
    ]);

        // Extract JSON from response (may be wrapped in markdown code blocks)
        let jsonText = text;
        const jsonMatch = text.match(/```(?:json)?\s*([\s\S]*?)\s*```/);
        if (jsonMatch) {
            jsonText = jsonMatch[1];
        }

        const parsed: unknown = JSON.parse(jsonText);

        // Validate structure
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
            throw new Error("Invalid response structure");
        }

        const candidate = parsed as Record<string, unknown>;
        if (
            typeof candidate.isCorrect !== "boolean" ||
            typeof candidate.feedback !== "string" ||
            candidate.feedback.length > 1000 ||
            !Array.isArray(candidate.diff) ||
            candidate.diff.length > 100
        ) throw new Error("Invalid response structure");

        const diff = candidate.diff.map((item): DiffItem => {
            if (!item || typeof item !== "object") throw new Error("Invalid diff item");
            const entry = item as Record<string, unknown>;
            if (
                typeof entry.word !== "string" ||
                entry.word.length > 100 ||
                !["correct", "incorrect", "missing"].includes(String(entry.status))
            ) throw new Error("Invalid diff item");
            return { word: entry.word, status: entry.status as DiffItem["status"] };
        });

        return NextResponse.json({
            isCorrect: candidate.isCorrect,
            feedback: candidate.feedback,
            diff,
        });
    } catch (error) {
        console.error("LM Studio API error:", error);

        // Fallback to exact-match comparison
        if (userAnswer && correctAnswer) {
            const result = fallbackCheck(userAnswer, correctAnswer);
            
            return NextResponse.json(result);
        }
        return NextResponse.json(
            { error: "Failed to process request" },
            { status: 500 }
        );
    }
}
