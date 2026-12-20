import Foundation

/// The live Supabase project, shared by the app (SupabaseAPI) and the App Clip (LoreClip/ClipAPI).
/// Moved here unchanged from SupabaseAPI.swift so both targets read one copy. The anon key is the
/// project's public client key (row level security decides what it can read), not a secret.
enum SupabaseProject {
    static let url = "https://uuvmkntzriiwnrqbjdtg.supabase.co"
    static let anonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InV1dm1rbnR6cmlpd25ycWJqZHRnIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODI2NjY4NDksImV4cCI6MjA5ODI0Mjg0OX0.cQlz33AjVf8l7aCg7lvb01L2c6QjxFGbi_SJQxzkCyA"
}
