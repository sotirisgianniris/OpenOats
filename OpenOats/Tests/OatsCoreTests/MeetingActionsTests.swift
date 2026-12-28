import OatsCore
import Testing

struct MeetingActionsTests {
    @Test func emailContainsOnlyOutstandingTasksFromNotes() {
        let notes = """
        ## Summary
        - [ ] Not a task
        ## Action Items
        * [ ] Send the estimate [owner:: You] [due:: 2026-12-10]
        - [x] Already sent
        ## Transcript
        ## Action Items
        - [ ] Quoted in transcript
        """
        #expect(MeetingActions.openLines(in: notes).map(MeetingActions.emailText) ==
                ["Send the estimate (owner: You) (due: 2026-12-10)"])
    }
}
