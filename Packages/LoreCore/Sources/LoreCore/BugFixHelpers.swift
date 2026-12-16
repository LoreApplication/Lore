import Foundation

/// Width of the rank column in a night row: wide enough for every digit at the current text size.
/// A fixed cap cut ranks of 100 and up at the largest text sizes.
public func nightRankColumnWidth(rank: Int?, minimum: Double, perDigit: Double) -> Double {
    guard let rank else { return minimum }
    return max(minimum, Double(String(max(rank, 0)).count) * perDigit)
}

/// What the Top x% row shows after asking the server again. `answer` is nil when there was no
/// answer (offline, a server error): the row already showing stays. A real answer, including
/// "no bucket for you", replaces it.
public func cityRankToShow<T>(current: T?, answer: T??) -> T? {
    guard let answer else { return current }
    return answer
}
