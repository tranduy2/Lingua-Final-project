import { NextResponse } from "next/server";
import { createClient } from "@/lib/server";

async function getAuthenticatedClient() {
    const supabase = await createClient();
    const {
        data: { user },
        error,
    } = await supabase.auth.getUser();

    if (error || !user) {
        return {
            supabase,
            response: NextResponse.json({ error: "Unauthorized" }, { status: 401 }),
        };
    }

    return { supabase, response: null };
}

export async function GET() {
    try {
        const { supabase, response } = await getAuthenticatedClient();
        if (response) return response;

        const { data: hearts, error } = await supabase.rpc("get_user_hearts");
        if (error) {
            console.error("Unable to load daily hearts:", error);
            return NextResponse.json({ error: "Unable to load hearts" }, { status: 500 });
        }

        return NextResponse.json({ hearts: Math.max(0, Math.min(5, Number(hearts) || 0)) });
    } catch (error) {
        console.error("Get hearts API error:", error);
        return NextResponse.json({ error: "Internal server error" }, { status: 500 });
    }
}

export async function POST() {
    try {
        const { supabase, response } = await getAuthenticatedClient();
        if (response) return response;

        const { data: hearts, error } = await supabase.rpc("consume_user_heart");
        if (error) {
            console.error("Unable to consume heart:", error);
            return NextResponse.json({ error: "Unable to update hearts" }, { status: 500 });
        }

        return NextResponse.json({ hearts: Math.max(0, Math.min(5, Number(hearts) || 0)) });
    } catch (error) {
        console.error("Consume heart API error:", error);
        return NextResponse.json({ error: "Internal server error" }, { status: 500 });
    }
}
