import Foundation
import Testing
import WhogoesCore
import WhogoesInterface
import WhogoesStorage

@MainActor
struct NoticeTests {
  private let long = Made.noon - 90_000

  private func news(_ programs: [Program], _ changes: [Program.ID: Signer] = [:]) -> News {
    var news = News()
    news.programs = programs
    news.changes = changes
    return news
  }

  @Test func a_new_program_is_told_once_the_first_day_is_over() {
    let program = Made.program("Letterbox")
    let entries = [Made.entry(program, "203.0.113.5", 1, 1)]
    #expect(Notice(news([program]), entries: entries, began: nil, now: Made.noon) == nil)
    #expect(
      Notice(news([program]), entries: entries, began: Made.noon - 3600, now: Made.noon) == nil)
    let notice = Notice(news([program]), entries: entries, began: long, now: Made.noon)
    #expect(notice?.title == "Letterbox is new")
    #expect(notice?.text == "Example Works\nConnects to 203.0.113.5")
    #expect(notice?.program == program.id)
  }

  @Test func many_make_one_message() {
    let programs = ["A", "B", "C", "D", "E"].map { Made.program($0) }
    let entries = programs.map { Made.entry($0, "203.0.113.5", 1, 1) }
    let notice = Notice(news(programs), entries: entries, began: long, now: Made.noon)
    #expect(notice?.title == "5 programs are new")
    #expect(notice?.text == "A, B, C and 2 more")
    #expect(notice?.program == nil)
  }

  @Test func who_stays_in_this_network_or_only_listens_is_no_news() {
    let (near, listening) = (Made.program("Printer"), Made.program("Sharing"))
    let entries = [
      Made.entry(near, "192.168.1.9", 1, 1), Made.entry(near, nil, 1, 1),
      Made.entry(listening, "203.0.113.5", 1, 1, isIncoming: true),
    ]
    #expect(Notice(news([near, listening]), entries: entries, began: long, now: Made.noon) == nil)
  }

  @Test func another_signer_is_told_at_once_also_in_the_first_day() {
    let program = Made.program("Letterbox", .nobody)
    let notice = Notice(
      news([program], [program.id: .developer(team: "A", name: "Example Works")]), entries: [],
      began: Made.noon, now: Made.noon)
    #expect(notice?.title == "Letterbox has another signer")
    #expect(notice?.text == "Was Example Works, now Not signed")
  }

  @Test func the_monitor_tells_what_the_history_did_not_know() async throws {
    func watched(_ name: String, before: Double = 0) -> Watched {
      Watched(
        entries: [Made.entry(Made.program(name), "203.0.113.5", 1, 1, before: before)],
        sight: .everything)
    }
    let monitor = Monitor(
      watching: Script([
        watched("Letterbox", before: 90_000), watched("Letterbox"), watched("Songbird"),
        watched("Songbird"),
      ]), history: try History(file: Made.file()), calendar: Made.calendar)
    var told: [String] = []
    monitor.notify = { told.append($0.title) }
    await monitor.tick(at: Made.noon - 90_000)
    for step in 0..<3 { await monitor.tick(at: Made.noon + Double(step) * 10) }
    #expect(told == ["Songbird is new"])
  }
}
