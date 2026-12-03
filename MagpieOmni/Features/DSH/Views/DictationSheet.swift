import SwiftUI

struct DictationSheet: View {
    let insert: (String) -> Void
    var body: some View { VoiceDictationSheet(insert: insert) }
}
