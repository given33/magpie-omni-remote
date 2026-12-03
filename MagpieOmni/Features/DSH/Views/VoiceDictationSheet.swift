import SwiftUI

struct VoiceDictationSheet: View {
    let insert: (String) -> Void
    var body: some View { OmniVoiceEditor(insert: insert) }
}
