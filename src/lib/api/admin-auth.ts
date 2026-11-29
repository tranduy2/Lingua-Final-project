import { NextResponse } from "next/server";
import { createClient } from "@/lib/server";

export async function requireAdmin() {
    const supabase = await createClient();
    const {
        data: { user },
        error: authError,
    } = await supabase.auth.getUser();

    if (authError || !user) {
        return {
            supabase,
            user: null,
            response: NextResponse.json(
                { error: "Unauthorized" },
                { status: 401 }
            ),
        };
    }

    const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("role")
        .eq("id", user.id)
        .maybeSingle();

    if (profileError) {
        return {
            supabase,
            user,
            response: NextResponse.json(
                {
                    error: "Unable to verify admin access",
                    details: profileError.message,
                },
                { status: 500 }
            ),
        };
    }

    if (profile?.role !== "admin") {
        return {
            supabase,
            user,
            response: NextResponse.json(
                { error: "Forbidden: admin access required" },
                { status: 403 }
            ),
        };
    }

    return { supabase, user, response: null };
}
