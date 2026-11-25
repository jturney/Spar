/// The values of one longest strictly increasing subsequence of `sequence`.
///
/// `ForEach` keeps the children whose old positions form this subsequence where they are and
/// moves only the others, which is the fewest moves that reorder the children.
func longestIncreasingSubsequence(_ sequence: [Int]) -> Set<Int> {
    // tails[k] is the index in `sequence` of the smallest tail of an increasing run of length k+1.
    var tails: [Int] = []
    var previous = [Int](repeating: -1, count: sequence.count)
    for (index, value) in sequence.enumerated() {
        var low = 0
        var high = tails.count
        while low < high {
            let middle = (low + high) / 2
            if sequence[tails[middle]] < value {
                low = middle + 1
            } else {
                high = middle
            }
        }
        if low > 0 {
            previous[index] = tails[low - 1]
        }
        if low == tails.count {
            tails.append(index)
        } else {
            tails[low] = index
        }
    }
    var result = Set<Int>()
    var index = tails.last ?? -1
    while index >= 0 {
        result.insert(sequence[index])
        index = previous[index]
    }
    return result
}
