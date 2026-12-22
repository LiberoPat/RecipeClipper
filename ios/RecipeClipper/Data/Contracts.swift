import Combine
import Foundation

// The seams between layers. ViewModels depend only on these protocols, never on SQLite,
// URLSession or UserDefaults, so they stay unit-testable with hand-written fakes
// (RecipeClipperTests/Fakes). Mirrors Android's RecipeRepository / ListRepository /
// AppPreferences / Clock interfaces one to one.

/// While the free tier (#107) is off, history keeps this many unprotected recipes.
let historyLimit = LibraryLimit.historyRecipes

/// The current wall-clock time in epoch milliseconds. A seam so a test can line up timer
/// deadlines with its own virtual time.
protocol Clock {
    func now() -> Int64
}

struct SystemClock: Clock {
    func now() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }
}

/// Fetches and parses one recipe page. Pure network + parse; persists nothing.
protocol RecipeSource {
    func fetch(url: String) async -> ParseResult
    /// `fetch`, plus the page's text when it loaded but held no recipe data (#103), for the
    /// on-device model to pick one from. A source that can't say gives no text.
    func fetchPage(url: String) async -> FetchedPage
    /// Whether a failed fetch of `url` may go on to the page as an off-screen browser renders
    /// it, and to the on-device model reading its text: only for pages the blog parsers read.
    /// A Reddit post (#11) is read only through its `.json` listing.
    func readsRenderedPage(url: String) -> Bool
}

extension RecipeSource {
    func fetchPage(url: String) async -> FetchedPage { FetchedPage(result: await fetch(url: url)) }
    func readsRenderedPage(url: String) -> Bool { true }
}

/// A fetch's result, and `page` only when that is `.noRecipeFound` on a page that loaded.
/// `challenge`: the refusal was Cloudflare's bot check (`CloudflareChallenge`, #220), which a
/// second plain fetch wouldn't pass, so the repository skips its retry.
struct FetchedPage {
    var result: ParseResult
    var page: PageText? = nil
    var challenge = false
    /// With `page`: the recipes written inside the page's article (`ArticleRecipeParser`, #435),
    /// for the cook to check.
    var articles: [ArticleRecipe] = []
}

/// The on-device model reading a page with no recipe data (#103), beside `StepShortener`:
/// `FoundationModelsPageRecipeExtractor` is the real one (Apple's Foundation Models, guided
/// generation); tests use `FakePageRecipeExtractor`. The parsers never call it: the repository
/// does, only after they found nothing.
protocol PageRecipeExtractor: AnyObject {
    /// How much page text, in characters, it can read now for a recipe in `language` ("en"), or
    /// nil when it can't (an unsupported phone or language, or a model not ready).
    func windowChars(language: String) async -> Int?
    /// What the model picked out of `text` as the recipe, or nil. Unchecked: `PageRecipeCheck`
    /// keeps only what is on the page.
    func extract(_ text: String, language: String) async -> PageSelection?
}

/// Reads nothing: the default for tests that aren't about extraction, and the UI-test graph.
final class NoPageRecipeExtractor: PageRecipeExtractor {
    func windowChars(language: String) async -> Int? { nil }
    func extract(_ text: String, language: String) async -> PageSelection? { nil }
}

/// The on-device model making typed decisions (#104), Android's `DecisionModel`:
/// `FoundationModelsDecisionModel` is the real one; tests use `FakeDecisionModel`.
protocol DecisionModel: AnyObject {
    /// True when it can answer now for a recipe in `language` ("en").
    func supports(language: String) async -> Bool
    /// One reply, unchecked (`DecisionRule` judges it), or nil when the model can't answer right
    /// now: nothing is cached and it is asked again next time.
    func ask(_ prompt: DecisionPrompt) async -> DecisionReply?
}

/// The on-device model's typed decisions (#104): asked lazily, judged, cached.
protocol DecisionRepository: AnyObject {
    /// Every cached answer, then every change. `.none` while the `aiDecisions` flag is off.
    func observe() -> AnyPublisher<Decisions, Never>
    func current() async -> Decisions
    /// Asks the model each question not cached yet, `DecisionRule.asks` times, and caches the
    /// judged answer. Nothing with the flag off or in a language the model can't do.
    func decide(_ questions: [DecisionQuestion]) async
}

/// Loads a page in an off-screen browser, lets its JavaScript run, and returns the resulting
/// HTML (Android's RenderedPageSource). The repository's last resort once the direct fetch and
/// its retry end `.blocked` or `.noRecipeFound`. `WebViewRenderedPageSource` is the real one,
/// built on the main actor in AppContainer; parsing stays with the pure parsers.
protocol RenderedPageSource {
    /// The page's `document.documentElement.outerHTML` once loaded and settled; nil if it
    /// couldn't be loaded, or when the calling task is cancelled (which stops the load). The
    /// caller caps the overall time.
    ///
    /// While the settled page is Cloudflare's challenge (`CloudflareChallenge`, #220), it isn't
    /// handed back: `onChallenge` is called (perhaps more than once) and the load goes on waiting
    /// for the page the check moves on to, until the caller's cap. The caller gives a challenge
    /// longer, and treats one still showing at the cap as needing a person.
    func render(url: String, onChallenge: @escaping () -> Void) async -> String?
}

extension RenderedPageSource {
    func render(url: String) async -> String? { await render(url: url, onChallenge: {}) }
}

/// Renders nothing: the default where the fallback isn't wanted (tests that aren't about it,
/// the UI-test graph).
struct NoRenderedPageSource: RenderedPageSource {
    func render(url: String, onChallenge: @escaping () -> Void) async -> String? { nil }
}

/// The hosts whose Cloudflare check (#220) the app's browser passed lately (Android's
/// `ClearedHosts`). A plain fetch of such a host would only be refused (the `cf_clearance` cookie
/// lives in the web view's store, and handing it to URLSession would be a fingerprint trick), so
/// the repository renders its pages first. `FileClearedHosts` is the real one.
protocol ClearedHosts: AnyObject {
    /// Whether `host` passed the check within the last `clearedHostsTTL`.
    func isCleared(_ host: String) -> Bool
    /// `host` just got past the check (or loaded on its clearance): remember it.
    func record(_ host: String)
}

/// How long a pass is remembered: a day. Sites choose how long Cloudflare's clearance lasts
/// (often 30 minutes, up to a year); guessing long only costs a slower first try when a site no
/// longer checks, while guessing short costs the refused fetch and its retry. Android's `TTL_MS`.
let clearedHostsTTL: Int64 = 24 * 60 * 60 * 1000

/// Remembers nothing: the default for tests that aren't about it, and the share extension.
final class NoClearedHosts: ClearedHosts {
    func isCleared(_ host: String) -> Bool { false }
    func record(_ host: String) {}
}

/// Whether the device has a usable network (Android's Connectivity). A seam so RecipeViewModel
/// never touches Network.framework and a test can drive it; `PathConnectivity` is the real one.
protocol Connectivity: AnyObject {
    /// A fresh stream per call: the current state first, then every change, never repeating a
    /// value. Ends when the consuming task is cancelled.
    func onlineUpdates() -> AsyncStream<Bool>
}

extension Connectivity {
    /// Waits for the connection to go from offline to online. Already online is not a
    /// transition: a failure while connected waits for a drop and a return. True once that
    /// happens; false if the stream ends first (or the waiting task is cancelled).
    func waitForReconnect() async -> Bool {
        var sawOffline = false
        for await online in onlineUpdates() {
            if !online {
                sawOffline = true
            } else if sawOffline {
                return true
            }
        }
        return false
    }
}

/// Connectivity that never changes: one value, then silence. The default where no reconnect
/// behaviour is wanted (previews, and tests that aren't about it).
final class StaticConnectivity: Connectivity {
    private let online: Bool
    init(online: Bool = true) { self.online = online }

    func onlineUpdates() -> AsyncStream<Bool> {
        AsyncStream { $0.yield(online) }
    }
}

/// The platform and app version, as a site report states them (Android's AppInfo). A seam so
/// RecipeViewModel never reads the bundle or the OS and a test can pin the values;
/// `BundleAppInfo` is the real one.
protocol AppInfo {
    /// e.g. "iOS 17.5".
    var platform: String { get }
    /// e.g. "1.0 (1)": marketing version, then build number.
    var appVersion: String { get }
}

/// Fixed values: the default where the real ones don't matter (previews, and tests).
struct StaticAppInfo: AppInfo {
    var platform = "iOS 17.0"
    var appVersion = "1.0 (1)"
}

/// Fetches, parses and persists recipes.
protocol RecipeRepository: AnyObject {
    /// The share-target path: clean the link, fetch, parse, then persist (upsert + history
    /// cull). If the fetch fails but the link was saved before, the saved copy is returned
    /// (and its lastViewedAt bumped), so anything opened once still opens offline.
    ///
    /// `renderedPage` is Safari's own copy of the page (#35: the share extension's JavaScript
    /// preprocessing file hands over `document.documentElement.outerHTML`, already past
    /// whatever blocked a plain fetch). When given, it's parsed directly and the fetch is
    /// skipped; only if that page holds no recipe does the ordinary fetch (with its retry and
    /// rendered-browser fallback) run, exactly as if nothing had been given.
    ///
    /// A new link on a full free library (#107) whose recipes are all protected is shown but
    /// not kept: `.notKept(recipe)`, with no id.
    func importFromUrl(_ sharedUrl: String, renderedPage: String?) async -> ParseResult

    /// Saves a recipe that was shown but not kept (#107), once there is room (after unlocking).
    /// `.notKept` again if there still isn't.
    func keep(_ recipe: Recipe) async -> ParseResult

    /// Saves a recipe the user clipped by hand from a page with no recipe data (#37), keyed on
    /// the cleaned `sourceUrl` like an import: a link seen before keeps its id, note and list
    /// membership, and its content is replaced by the clip. Counts as a view. Returns the saved
    /// recipe, or `.error(.saveFailed)`, or `.notKept` on a full library (#107), which the clip
    /// screen doesn't leave.
    func saveClip(_ recipe: Recipe) async -> ParseResult

    /// A page the cook opened in the app's visible browser to pass Cloudflare's check (#220), as
    /// it stands now (`html`): read by the same parsers and saved like an import. Returns
    /// `.error(.humanCheck)` while it is still the check, the page's `.error(.noRecipeFound)`
    /// once past it with no recipe data, else the saved recipe (or `.notKept` on a full
    /// library). Past the check, the host is remembered, so its next import renders first.
    func importPage(_ sharedUrl: String, html: String) async -> ParseResult

    /// The saved recipe's id for each of `links` one is saved under (cleaned), for the chooser over
    /// a page's recipes (#435).
    func savedIds(links: [String]) async -> [String: Int64]

    /// "Update from source" (#29): fetches the recipe's link again and replaces the user's
    /// version with the site's, keeping the id, note and list membership, and making it PARSED.
    /// On any failure nothing changes and the cause is returned.
    func updateFromSource(id: Int64) async -> ParseResult

    /// Saves the user's edit of recipe `id`: the content becomes `draft`'s, `editedAt` is now,
    /// and a parsed recipe becomes EDITED. Nil if `draft` isn't a recipe (no name, or neither
    /// ingredients nor steps), the recipe is gone, or the save failed.
    func saveEdit(id: Int64, draft: RecipeDraft) async -> Recipe?

    /// Saves a recipe typed in by hand (MANUAL, with a `manual:` link). Nil as for `saveEdit`.
    /// On a full free library (#107) with nothing to make room, the recipe comes back with id
    /// 0: not kept, and the editor stays open. `language` is a scanned recipe's (#226), as its
    /// words said; a recipe typed in has none. `notes` is the recipe's note from the start (#334:
    /// shared text's lines the split left out), as the cook left it. `fromChat` saves it as read
    /// from a chat's JSON (#355): origin CHAT, otherwise the same as typed in. `basedOn` (#354) is
    /// the JSON's `isBasedOn`, a recipe's link as written: when it names a recipe here (by its saved
    /// link, or cleaned), the new recipe is saved as a version of it; anything else is ignored. Only
    /// with `fromChat` and the `recipeVersions` flag.
    func addManual(draft: RecipeDraft, language: String?, notes: String?, fromChat: Bool, basedOn: String?) async -> Recipe?

    /// Opens a recipe from history, a list or home. Counts as a view. Nil if it's gone.
    func open(id: Int64) async -> Recipe?

    /// The recipes with `ids` in one query, in no particular order, those gone meanwhile left
    /// out; not a view (#318: a list's cookbook).
    func byIds(_ ids: [Int64]) async -> [Recipe]

    func setChecked(id: Int64, checked: Set<Int>) async

    /// Saves the user's note on a recipe. A blank note is stored as no note.
    func setNotes(id: Int64, notes: String) async

    /// Saves where the cook stands. An empty `CookProgress` is stored as none.
    func setCookProgress(id: Int64, progress: CookProgress) async

    /// Every timer saved as running (by its deadline, past or not), whichever recipe's: what
    /// the countdowns outside the app (#309) are squared with (#333; Android's
    /// `runningTimers`).
    func runningTimers() async -> [StepAlarm]

    /// Saves the chosen servings; nil goes back to the recipe's own yield.
    func setServingsTarget(id: Int64, target: Int?) async

    /// Hard delete; memberships go with it. Nil if it was already gone.
    func delete(id: Int64) async -> DeletedRecipe?

    /// `delete` for several recipes in ONE transaction (#377): all go or none. Ids already gone
    /// are skipped; the rest come back in the order given, for one all-or-nothing `restoreAll`.
    func deleteAll(ids: [Int64]) async -> [DeletedRecipe]

    /// Undoes a burst of `delete`s, all or nothing (#345): under the free tier's limit a restore that
    /// would take the library past it restores none and answers `.libraryFull`, the same one
    /// `LibraryLimit` check as every other way in, in the one transaction. Unlocked, or with the
    /// free tier off, it always restores. Same ids, same list membership.
    func restoreAll(_ deleted: [DeletedRecipe]) async -> RestoreOutcome

    /// The `delete` stands (no undo now): removes what only an undo needed, its photo files (#116).
    func forget(_ deleted: DeletedRecipe) async

    /// Titles and ingredients containing `query` (case-insensitive, literal substring —
    /// never LIKE); everything when `query` is empty. Newest view first. Re-emits on change.
    func observeHistory(query: String) -> AnyPublisher<[RecipeSummary], Never>

    /// `observeHistory`, kept to the recipes in a list or those in none (#345: the Recipes
    /// filter); `.all` is `observeHistory(query:)`. The search still applies inside the filter.
    func observeHistory(query: String, filter: RecipeFilter) -> AnyPublisher<[RecipeSummary], Never>

    /// `observeHistory` kept to the recipes every one of `views` holds (#454: the filter sheet's Not in a
    /// list, Cooked and Came from, combined): each view's own test, AND-ed. The database answers it in its one
    /// query; the default intersects the single-view answers (test doubles), in the first one's order.
    func observeHistory(query: String, views: Set<RecipeFilter>) -> AnyPublisher<[RecipeSummary], Never>

    /// How many recipes there are, and how many are in a list: the Recipes filter's counts (#345).
    func observeRecipeCounts() -> AnyPublisher<RecipeCounts, Never>

    /// Every recipe's ingredient lines as stored, as they change (#378: "Uses what's in my pantry").
    func observeRecipeLines() -> AnyPublisher<[SavedRecipe], Never>

    /// The `limit` most recently viewed. Re-emits on change.
    func observeRecent(limit: Int) -> AnyPublisher<[RecipeSummary], Never>

    /// One recipe as it changes, without counting as a view (#286: Home's resume card follows
    /// the cook's saved place and timers); nil once it is gone.
    func observeRecipe(id: Int64) -> AnyPublisher<Recipe?, Never>

    /// The recipe `id` is a version of (#354), as it changes: nil for none, or once it is deleted.
    func observeBasedOn(id: Int64) -> AnyPublisher<RecipeLink?, Never>

    /// The versions saved from recipe `id` (#354), newest first, as they change.
    func observeVersions(id: Int64) -> AnyPublisher<[RecipeLink], Never>

    /// How many recipes are saved, of every kind but the tour's sample (#107: the Recipes
    /// screen's count; #151).
    func observeCount() -> AnyPublisher<Int, Never>

    /// The tour's sample recipe's id (#151), or nil if it isn't in the library.
    func sampleId() async -> Int64?

    /// Saves the tour's sample recipe (#151; `recipe` is `SampleRecipe.forLanguage`) as a typed-in
    /// recipe under `SampleRecipe.sourceUrl`. No library limit applies: it counts toward none, so
    /// it never removes a recipe. The sample already here keeps its id and content, and counts
    /// as a view. Nil if the save failed.
    func addSample(_ recipe: Recipe) async -> Int64?

    /// A sample saved before #179 kept the file's ISO times ("PT10M"): formats them as
    /// `SampleRecipe.forLanguage` now does ("10m"). Run at every launch; a no-op once they are
    /// formatted, when the sample is gone, or when the user has edited it (its times are theirs).
    func formatSampleTimes() async
}

/// How an undo of a delete went (#345).
enum RestoreOutcome: Equatable {
    case restored
    /// Not restored: the free library is at its limit, so the recipe stays deleted.
    case libraryFull
    /// Not restored: a database error, degraded to nothing as every other write.
    case failed
}

extension RecipeRepository {
    func forget(_ deleted: DeletedRecipe) async {}

    func savedIds(links: [String]) async -> [String: Int64] { [:] }

    /// Undoes one `delete`.
    @discardableResult
    func restore(_ deleted: DeletedRecipe) async -> RestoreOutcome { await restoreAll([deleted]) }

    /// A recipe typed in by hand, with no language of its own (#29).
    func addManual(draft: RecipeDraft) async -> Recipe? {
        await addManual(draft: draft, language: nil, notes: nil, fromChat: false, basedOn: nil)
    }

    func addManual(draft: RecipeDraft, language: String?) async -> Recipe? {
        await addManual(draft: draft, language: language, notes: nil, fromChat: false, basedOn: nil)
    }

    func addManual(draft: RecipeDraft, language: String?, notes: String?) async -> Recipe? {
        await addManual(draft: draft, language: language, notes: notes, fromChat: false, basedOn: nil)
    }

    func addManual(draft: RecipeDraft, language: String?, notes: String?, fromChat: Bool) async -> Recipe? {
        await addManual(draft: draft, language: language, notes: notes, fromChat: fromChat, basedOn: nil)
    }

    /// Test doubles that have nothing to do with recipe versions (#354) needn't implement these.
    func observeBasedOn(id: Int64) -> AnyPublisher<RecipeLink?, Never> { Just(nil).eraseToAnyPublisher() }
    func observeVersions(id: Int64) -> AnyPublisher<[RecipeLink], Never> { Just([]).eraseToAnyPublisher() }

    func observeCount() -> AnyPublisher<Int, Never> {
        observeHistory(query: "").map(\.count).removeDuplicates().eraseToAnyPublisher()
    }

    func observeHistory(query: String, views: Set<RecipeFilter>) -> AnyPublisher<[RecipeSummary], Never> {
        let asked = RecipeFilter.allCases.filter { $0 != .all && views.contains($0) }
        guard let first = asked.first else { return observeHistory(query: query, filter: .all) }
        guard asked.count > 1 else { return observeHistory(query: query, filter: first) }
        let answers = asked.dropFirst().reduce(observeHistory(query: query, filter: first).map { [$0] }.eraseToAnyPublisher()) {
            all, view in all.combineLatest(observeHistory(query: query, filter: view)).map { $0 + [$1] }.eraseToAnyPublisher()
        }
        return answers.map { lists in
            let kept = lists.dropFirst().map { Set($0.map(\.id)) }
            return lists[0].filter { row in kept.allSatisfy { $0.contains(row.id) } }
        }.eraseToAnyPublisher()
    }

    /// Test doubles that only know `observeHistory(query:)`: the filter is applied to its answer
    /// by `isSaved`, the same split the SQL makes by the cross-ref table.
    func observeHistory(query: String, filter: RecipeFilter) -> AnyPublisher<[RecipeSummary], Never> {
        observeHistory(query: query).map { rows in
            switch filter {
            case .all: rows
            case .inAList: rows.filter(\.isSaved)
            case .notInAList: rows.filter { !$0.isSaved }
            case .cooked: rows.filter { $0.lastCookedDay != nil }
            case .typed: rows.filter(\.isTyped)
            case .chat: rows.filter(\.isFromChat)
            }
        }.eraseToAnyPublisher()
    }

    /// Test doubles that have nothing to do with "Uses what's in my pantry" (#378) needn't implement it.
    func observeRecipeLines() -> AnyPublisher<[SavedRecipe], Never> { Just([]).eraseToAnyPublisher() }

    func observeRecipeCounts() -> AnyPublisher<RecipeCounts, Never> {
        observeHistory(query: "")
            .map {
                RecipeCounts(
                    all: $0.count, inList: $0.filter(\.isSaved).count,
                    cooked: $0.filter { $0.lastCookedDay != nil }.count, typed: $0.filter(\.isTyped).count,
                    chat: $0.filter(\.isFromChat).count
                )
            }
            .removeDuplicates().eraseToAnyPublisher()
    }

    /// Test doubles that have nothing to do with Home's resume card (#286) needn't implement it.
    func observeRecipe(id: Int64) -> AnyPublisher<Recipe?, Never> { Just(nil).eraseToAnyPublisher() }

    /// Test doubles that have nothing to do with the countdowns outside the app (#333) needn't implement it.
    func runningTimers() async -> [StepAlarm] { [] }

    // Test doubles that have nothing to do with the tour (#151) needn't implement these.
    func sampleId() async -> Int64? { nil }
    func addSample(_ recipe: Recipe) async -> Int64? { nil }
    func formatSampleTimes() async {}
}

/// Schedules the background "time's up" alert for a running step timer, so it still sounds
/// with the app in the background or killed (Android's `TimerAlarmScheduler`). A seam: the
/// ViewModel never touches UserNotifications, and tests pass a fake. The real one is
/// `NotificationTimerScheduler`. Every call is idempotent.
@MainActor
protocol TimerAlarmScheduler: AnyObject {
    func schedule(_ alarm: StepAlarm)
    func cancel(recipeId: Int64, step: Int)
    /// Drops every pending alert for `recipeId` and schedules `alarms` instead. On opening a
    /// recipe: a local notification has no receiver that could check it is still wanted, so
    /// one left over from a re-share that changed the steps must be removed here.
    func replaceAll(recipeId: Int64, with alarms: [StepAlarm])
    /// The timer ran out while its recipe was on screen, where the in-app beep sounds: its
    /// countdown (#309) goes. The alert is left alone: delivered, or being delivered.
    func ended(recipeId: Int64, step: Int)
    /// Keeps only `running`'s countdowns (#309), the database's running timers (#333): a deleted
    /// recipe, a re-share or an edit that changed the steps, or `liveTimers` turned off (then
    /// none stay) leaves nothing counting down for a timer the app has no record of. Alerts are
    /// left alone: `replaceAll` squares them when the recipe is opened. Called through
    /// `TimerCountdownSync`.
    func reconcile(running: [StepAlarm])
}

/// Schedules the evening and Tonight reminders (#397; Android arms alarms, `MealReminderScheduler`).
/// The real one is `NotificationMealReminderScheduler`; tests pass a fake.
@MainActor
protocol MealReminderScheduler: AnyObject {
    /// Replaces whatever was scheduled with `reminders` (soonest first), each firing at its kind's
    /// time of day; empty cancels all.
    func replaceAll(_ reminders: [ScheduledMealReminder])
}

/// A reminder and the minute of its day it fires at, for `MealReminderScheduler`.
struct ScheduledMealReminder: Equatable {
    let reminder: MealReminder
    let minute: Int
}

/// Schedules the pantry's expiry reminders (#52; Android's `ExpiryReminderScheduler`). The real
/// one is `NotificationExpiryReminderScheduler`; tests pass a fake.
@MainActor
protocol ExpiryReminderScheduler: AnyObject {
    /// Replaces whatever was scheduled with `reminders` (soonest first); empty cancels all.
    func replaceAll(_ reminders: [ExpiryReminder])
}

/// Asks to post notifications (Android asks in the Settings screen, which holds the Activity).
/// A seam so the Settings ViewModel can be tested, and UI tests never meet the system prompt.
@MainActor
protocol NotificationPermission: AnyObject {
    /// True when notifications are allowed, asking first if the user hasn't answered yet. The
    /// system asks once; after a refusal this answers false at once.
    func request() async -> Bool

    /// Whether notifications are allowed right now, without asking (#397: the Week page says when a
    /// reminder is on and they are not).
    func allowed() async -> Bool
}

extension RecipeRepository {
    /// One `delete` after another: the default for a repository that has no transaction to share.
    func deleteAll(ids: [Int64]) async -> [DeletedRecipe] {
        var gone: [DeletedRecipe] = []
        for id in ids { if let deleted = await delete(id: id) { gone.append(deleted) } }
        return gone
    }

    /// The ordinary case: nothing rendered already, so the repository fetches. Every caller but
    /// the Safari share extension (#35) uses this.
    func importFromUrl(_ sharedUrl: String) async -> ParseResult {
        await importFromUrl(sharedUrl, renderedPage: nil)
    }
}

/// List membership. Separate from RecipeRepository on purpose (see docs/decisions.md, Lists).
protocol ListRepository: AnyObject {
    /// Every list with its recipe count, in the cook's own order (#381): sortOrder, then id.
    func observeLists() -> AnyPublisher<[RecipeList], Never>

    /// Same, each also saying whether it contains `recipeId`.
    func observeListsFor(recipeId: Int64) -> AnyPublisher<[RecipeList], Never>

    /// The recipes in one list, most recently added first.
    func observeRecipesIn(listId: Int64) -> AnyPublisher<[RecipeSummary], Never>

    /// The Lists screen's covers (#286): list id to up to four photo URLs from the recipes in
    /// it, most recently added first. A list with no photo is absent.
    func observeCoverPhotos() -> AnyPublisher<[Int64: [CoverPhoto]], Never>

    /// The covers of lists whose recipes have no photo (#403): list id to up to four of those
    /// recipes' image sources, most recently added first. Used only for a list `observeCoverPhotos`
    /// has none for; a list with a photo is shown with photos alone.
    func observeCoverPlaceholders() -> AnyPublisher<[Int64: [NoPhotoSource]], Never>

    /// Every saved recipe (in at least one list) with its ingredient lines, for "Use it up" (#305).
    func observeSavedRecipes() -> AnyPublisher<[SavedRecipe], Never>

    /// Writes immediately. Adding is insert-or-ignore: re-adding never rewrites addedAt.
    func setMembership(recipeId: Int64, listId: Int64, inList: Bool) async

    /// `setMembership` for several recipes in one transaction (#377): ticking a list for a
    /// selection adds all (insert-or-ignore, so a recipe already in keeps its addedAt), unticking
    /// removes all.
    func setMembershipAll(recipeIds: [Int64], listId: Int64, inList: Bool) async

    /// For each list, how many of `recipeIds` it contains (#377): what the sheet draws its
    /// tri-state checkboxes from. A list holding none may be absent.
    func observeMembershipCounts(recipeIds: [Int64]) -> AnyPublisher<[Int64: Int], Never>

    /// Creates a user list (name trimmed) and, when given, puts `addRecipeId` straight in,
    /// in one transaction. Returns the new list's id.
    @discardableResult
    func createList(name: String, addRecipeId: Int64?) async -> Int64

    /// The cook's new order for the lists (#381): `orderedIds` first, in that order, then any
    /// list not named in the order it had. Stored, so every place lists are shown follows it.
    func reorderLists(_ orderedIds: [Int64]) async

    /// `createList` with several recipes put straight in (#377), still one transaction.
    @discardableResult
    func createList(name: String, addRecipeIds: [Int64]) async -> Int64

    func rename(listId: Int64, name: String) async

    /// Refused for Favorites (guard lives in the SQL). Never deletes the recipes in it.
    func deleteList(listId: Int64) async
}

/// Export and import of every recipe and list as one file (#26; Android's BackupRepository).
protocol BackupRepository: AnyObject {
    /// Everything, as the text of one export file.
    func export() async -> Result<ExportedBackup, BackupError>

    /// Merges an export file into what's here (never replaces, never deletes; see
    /// BackupMerger). A file that can't be read writes nothing and says why.
    func importBackup(_ package: BackupPackage) async -> Result<ImportSummary, BackupError>
}

extension BackupRepository {
    /// A plain JSON export: no pictures.
    func importBackup(_ text: String) async -> Result<ImportSummary, BackupError> {
        await importBackup(BackupPackage(json: text))
    }

    /// Reads a picked file and merges it in: Settings' Import and Home's Restore (#150) alike.
    func importFile(_ url: URL, files: BackupFiles) async -> Result<ImportSummary, BackupError> {
        switch await files.read(url) {
        case .failure(let error): return .failure(error)
        case .success(let package): return await importBackup(package)
        }
    }
}

/// The file that carries picked recipes and items to someone else's Recipe Clipper (#149, phase
/// 2; Android's ShareFileRepository; the rules are `ShareFile`). Nothing is sent anywhere from
/// here: the screen hands the file to the user's own share sheet.
protocol ShareFileRepository: AnyObject {
    /// The file for recipe `recipeId`, complete; nil if it's gone or can't be read.
    func recipeFile(recipeId: Int64) async -> String?

    /// The file for every grocery item not ticked off, with the recipes they came from; nil
    /// when none is left to buy.
    func groceriesFile() async -> String?

    /// The file for every pantry item in stock; nil when none is.
    func pantryFile() async -> String?

    /// Merges what the receiver chose from `file`; a failure writes nothing.
    func receive(_ file: Backup, choice: ShareChoice) async -> Result<ImportSummary, BackupError>
}

/// Where an export file is written and a picked one is read (Android's BackupFiles), so the
/// Settings ViewModel stays free of the file system and its test can use a fake.
protocol BackupFiles: AnyObject {
    /// Writes `json` as `recipe-clipper-YYYY-MM-DD.json`, or with `photos` (#116: path in the
    /// zip to the stored file) as a `.zip` of both, and returns its URL for the share sheet, or
    /// nil if it couldn't be written.
    func writeExport(json: String, exportedAt: Int64, photos: [String: URL]) async -> URL?

    /// The picked file: a plain JSON export, or a zip with its pictures unpacked. `.readFailed`
    /// if it couldn't be read, or `.notABackup` if its JSON is far bigger than any export (or
    /// not text), or a zip holds none.
    func read(_ url: URL) async -> Result<BackupPackage, BackupError>
}

/// Far beyond any real export (a few hundred recipes is well under 2 MB).
let backupMaxBytes = 20 * 1024 * 1024

/// `recipe-clipper-YYYY-MM-DD.json`, in the phone's time zone.
func backupFileName(exportedAt: Int64, zip: Bool = false) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    let date = Date(timeIntervalSince1970: TimeInterval(exportedAt) / 1000)
    return "recipe-clipper-" + formatter.string(from: date) + (zip ? ".zip" : ".json")
}

/// The week meal plan (#49; Android's MealPlanRepository): what is planned on which day, and
/// the meal types it is sorted by. Every write lands at once.
protocol MealPlanRepository: AnyObject {
    /// Every meal type, in the user's order. Re-emits on change.
    func observeMealTypes() -> AnyPublisher<[MealType], Never>

    /// The meals planned from day `start` to `end` inclusive (epoch days), in plan order.
    func observeDays(start: Int64, end: Int64) -> AnyPublisher<[PlannedMeal], Never>

    /// Plans `recipeId` on `day`; `servings` nil means the recipe's own yield. False when the
    /// write failed (a caller guarding a tap frees it then, #332).
    @discardableResult
    func addRecipe(recipeId: Int64, day: Int64, mealTypeId: Int64, servings: Int?) async -> Bool

    /// Plans a free-text note on `day`. A blank note is ignored.
    func addNote(_ note: String, day: Int64, mealTypeId: Int64) async

    /// Moves a meal to another day or meal type, at the end of its new slot.
    func move(entryId: Int64, day: Int64, mealTypeId: Int64) async

    /// Removes a meal from the plan (never the recipe). Nil if it was already gone.
    func delete(entryId: Int64) async -> DeletedMeal?

    /// Undoes `delete`: the same meal, in the same place.
    func restore(_ deleted: DeletedMeal) async

    /// Skip tonight (#398): skips the planned meal `mealId` with `choice`, every move in one
    /// transaction (see `PlanShift`); `today` and `lastDay` (the last day the plan shows) are the
    /// caller's. Nil when nothing was skipped: the meal is gone, is in the past, or the write failed.
    func skip(mealId: Int64, choice: PlanShift.Choice, today: Int64, lastDay: Int64) async -> SkippedMeals?

    /// Undoes `skip`: every meal it moved or removed back as it was.
    func undoSkip(_ skipped: SkippedMeals) async

    /// A user's own meal type, last in the order. A blank name is ignored.
    func addMealType(name: String) async

    func renameMealType(id: Int64, name: String) async

    /// Saves the whole order at once, as the meal-types screen shows it.
    func reorderMealTypes(_ orderedIds: [Int64]) async

    /// Deletes a user's meal type; its meals move to Dinner. Seeded types are ignored.
    func deleteMealType(id: Int64) async

    // MARK: Reusable weekly menus (#52)

    /// Every saved menu, by name.
    func observeMenus() -> AnyPublisher<[WeekMenu], Never>

    /// Saves the seven days from `weekStart` as a new menu called `name`, each meal on its
    /// weekday counted from the locale's `firstDayOfWeek` (#232). A blank name or an empty week
    /// saves nothing; returns whether a menu was saved.
    func saveWeekAsMenu(name: String, weekStart: Int64, firstDayOfWeek: Int) async -> Bool

    /// Adds a menu's meals to the seven days from `weekStart`, each on its weekday (#232), after
    /// what is planned there. Never changes or removes a meal already planned. Returns how many
    /// meals it added.
    func applyMenu(id: Int64, weekStart: Int64, firstDayOfWeek: Int) async -> Int

    /// A blank name is ignored.
    func renameMenu(id: Int64, name: String) async

    /// Deletes a menu; the plan and the recipes are untouched.
    func deleteMenu(id: Int64) async
}

/// What `skip` did: its `result` (which meals moved, where from and to: the seam for #396), and
/// what `undoSkip` needs. Opaque to callers beyond `result`.
struct SkippedMeals: Equatable {
    let result: PlanShift.Result
    let before: [MealPlanEntryRecord]
}

/// What a meal-plan delete removed, for `restore`. Opaque to callers.
struct DeletedMeal: Equatable {
    let entry: MealPlanEntryRecord
}

/// The grocery list (#50; Android's GroceryRepository). Every write lands at once.
protocol GroceryRepository: AnyObject {
    /// Every item on the list, in the order added. Re-emits on change.
    func observeItems() -> AnyPublisher<[GroceryItem], Never>

    /// The title of every recipe an item on the list came from, by recipe id (#149: "Send list"
    /// names them). Re-emits on change.
    func observeRecipeTitles() -> AnyPublisher<[Int64: String], Never>

    /// Adds `lines` at the end of the list, each in the aisle its name belongs to. Blank lines
    /// are skipped.
    func add(_ lines: [NewGroceryLine]) async

    func setChecked(_ ids: [Int64], checked: Bool) async

    /// Moves items to another aisle: the user's choice, kept from then on.
    func setAisle(_ ids: [Int64], aisle: Aisle) async

    /// Links items to a recipe, with the planned day it is for when the recipe is planned (#422), or
    /// with a nil `recipeId` takes the link off. The user's choice: a typed item has no recipe of its own.
    func setRecipe(_ ids: [Int64], recipeId: Int64?, plannedDay: Int64?) async
    /// Files items the keyword table left in Other into the model's `aisle` (#104), only while
    /// they are still in Other: a move the user made meanwhile stands.
    func fileFromOther(_ ids: [Int64], aisle: Aisle) async

    /// Deletes items; nil when none were there.
    func delete(_ ids: [Int64]) async -> DeletedGroceries?

    /// Deletes every checked item; nil when none was checked.
    func clearChecked() async -> DeletedGroceries?

    /// Undoes `delete` or `clearChecked`: the same items, in the same places.
    func restore(_ deleted: DeletedGroceries) async

    /// The recipes planned from day `start` to `end` inclusive, with their ingredients.
    func plannedIngredients(start: Int64, end: Int64) async -> [PlannedIngredients]
}

/// The pantry (#51). Shaped like GroceryRepository: every write lands at once.
protocol PantryRepository: AnyObject {
    /// Every item, re-emitted on change.
    func observeItems() -> AnyPublisher<[PantryItem], Never>

    /// Everything in the pantry now, for a one-off match (the grocery sheet's first ticks).
    func items() async -> [PantryItem]

    /// Adds an item in stock, in its `aisle` or else the one its name belongs to. Returns its id,
    /// for an undo to `delete` it; nil when the name was blank (ignored) or the write failed.
    @discardableResult
    func add(_ item: NewPantryItem) async -> Int64?

    /// Sets the stock state (#194) without touching the bought day. Use `restock` for back in
    /// stock after buying.
    func setStock(_ ids: [Int64], stock: PantryStock) async

    /// Back in stock (and no longer running low), bought on `day` (an epoch day).
    func restock(_ ids: [Int64], day: Int64) async

    /// A blank name is ignored; a blank quantity is none.
    func edit(_ id: Int64, _ edit: PantryEdit) async

    /// The rows `ids` as they are now, to undo a change to them.
    func snapshot(_ ids: [Int64]) async -> PantrySnapshot

    /// Deletes an item; nil when it was already gone.
    func delete(_ id: Int64) async -> PantrySnapshot?

    /// The selection's Remove (#258): deletes every item in `ids` in one transaction and returns
    /// them for `restore`; nil when none was there (or the write failed).
    func delete(_ ids: [Int64]) async -> PantrySnapshot?

    /// "Clear run-out items" (#194): deletes every item that has run out, in one transaction, and
    /// returns them for `restore`; nil when nothing had run out (or the write failed). The grocery
    /// list is not touched.
    func deleteRunOut() async -> PantrySnapshot?

    /// Puts rows back exactly as `snapshot` had them.
    func restore(_ snapshot: PantrySnapshot) async
}

/// Pantry rows as they were, for `restore`. Opaque to callers.
struct PantrySnapshot: Equatable {
    let items: [PantryItemRecord]
}

/// What a grocery delete removed, for `restore`. Opaque to callers.
struct DeletedGroceries: Equatable {
    let items: [GroceryItemRecord]
}

/// Today and the first day of the week on the user's calendar (#49; Android's PlanCalendar).
/// A seam so the Week and plan-sheet ViewModels never read the clock, zone or locale.
protocol PlanCalendar {
    /// Today, as an epoch day (see `PlanDays`).
    func today() -> Int64

    /// 1 = Sunday … 7 = Saturday, the locale's own: the month grid's columns and menus' weekdays
    /// (the Week's weeks start today, #232).
    func firstDayOfWeek() -> Int

    /// Now, in epoch millis: when a calendar file (#52) was made.
    func now() -> Int64
}

struct SystemPlanCalendar: PlanCalendar {
    let clock: Clock

    func today() -> Int64 { PlanDays.today(millis: clock.now()) }
    func firstDayOfWeek() -> Int { Calendar.current.firstWeekday }
    func now() -> Int64 { clock.now() }
}

/// The user's global defaults. Read and written through the vars; `settings` publishes them so
/// a screen left open underneath Settings follows a change as it is made (#24), like
/// Android's `AppPreferences.settings` Flow.
protocol AppPreferences: AnyObject {
    var unitSystem: UnitSystem { get set }
    var convertLiquids: Bool { get set }
    var temperatureUnit: TemperatureUnit { get set }
    var darkWhileCooking: Bool { get set }
    /// A morning notification when something in the pantry is about to expire (#52). Off by
    /// default; Settings turns it on only once notifications are allowed.
    var expiryReminders: Bool { get set }
    /// The evening-before reminder of tomorrow's planned meals (#397), at `eveningReminderMinute`. On
    /// by default, once notifications are allowed (the owner's call on #397): nothing is sent
    /// without the permission, and Settings asks for it when the switch is turned on.
    var eveningReminder: Bool { get set }
    /// Whether the cook ever set `eveningReminder`'s switch (#413): its "on" by default is a Pro
    /// default, so without Pro only a reminder the cook turned on runs.
    var eveningReminderChosen: Bool { get }
    /// When the evening reminder fires, in minutes since local midnight (default 19:00).
    var eveningReminderMinute: Int { get set }
    /// The optional afternoon "Tonight" reminder (#397), at `tonightReminderMinute`. Off by default.
    var tonightReminder: Bool { get set }
    /// When the Tonight reminder fires, in minutes since local midnight (default 16:00).
    var tonightReminderMinute: Int { get set }
    /// Chef mode (#100): short steps written on the device, in the reading view and cook mode.
    /// Off by default, and only offered behind the `chefMode` flag on a phone that can do it.
    var chefMode: Bool { get set }
    /// Ingredient amounts inside steps (#101): "Add the carrots" reads "Add 2 carrots". Off by
    /// default, and shown only with the `amountsInSteps` flag on.
    var amountsInSteps: Bool { get set }
    /// The Recipes screen's sort (#102): a view preference, kept so it survives leaving the screen.
    var recipeSort: RecipeSort { get set }
    /// The Recipes screen's layout (#380), rows or a photo grid: a view preference like `recipeSort`.
    var recipesLayout: RecipesLayout { get set }
    /// "Show today's meal" (#448): the Today card (#402) at the top of Recipes or Home. On by
    /// default; only counted with the `todayCardClose` flag.
    var showTodayCard: Bool { get set }
    /// The local day (an epoch day) the Today card's close button was last tapped (#448), or nil:
    /// the card stays away for the rest of that day only.
    var todayCardDismissedDay: Int64? { get set }

    /// The current values first, then every change, never repeating a value. Delivery may be
    /// asynchronous, so a subscriber receives on main.
    var settings: AnyPublisher<AppSettings, Never> { get }
}

extension AppPreferences {
    /// The values as they are right now.
    var current: AppSettings {
        AppSettings(
            unitSystem: unitSystem,
            convertLiquids: convertLiquids,
            temperatureUnit: temperatureUnit,
            darkWhileCooking: darkWhileCooking,
            expiryReminders: expiryReminders,
            chefMode: chefMode,
            amountsInSteps: amountsInSteps,
            recipeSort: recipeSort,
            recipesLayout: recipesLayout,
            eveningReminder: eveningReminder,
            eveningReminderMinute: eveningReminderMinute,
            tonightReminder: tonightReminder,
            tonightReminderMinute: tonightReminderMinute,
            eveningReminderChosen: eveningReminderChosen,
            showTodayCard: showTodayCard,
            todayCardDismissedDay: todayCardDismissedDay
        )
    }
}

/// When each recipe's "Update the pantry" sheet (#147) was last confirmed or dismissed, so one
/// cooking is never offered twice: finishing cook mode and then adding a photo, or two photos of
/// one dinner (Android's `UseUpLog`). Recipe id to epoch milliseconds, in the settings' suite
/// under `pantry_use_up`, as Android's `unit_preferences`; `UserDefaultsAppPreferences` implements
/// it. Nothing is cleaned up when a recipe is deleted, because nothing needs to be: the ViewModel
/// keeps only the entries still inside the window each time it writes, and recipe ids are never
/// reused (AUTOINCREMENT), so a deleted recipe's entry can't hold back another recipe.
protocol UseUpLog: AnyObject {
    var useUps: [Int64: Int64] { get set }
}

enum UseUpLogFormat {
    static let key = "pantry_use_up"

    /// `id:millis` pairs, comma-separated; anything unreadable is skipped.
    static func decode(_ text: String?) -> [Int64: Int64] {
        var useUps: [Int64: Int64] = [:]
        for pair in (text ?? "").split(separator: ",") {
            let parts = pair.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let id = Int64(parts[0].trimmingCharacters(in: .whitespaces)),
                  let at = Int64(parts[1].trimmingCharacters(in: .whitespaces)) else { continue }
            useUps[id] = at
        }
        return useUps
    }

    static func encode(_ useUps: [Int64: Int64]) -> String {
        useUps.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
    }
}

/// What Ask an AI's "Plan my week" remembers between openings (#392): the meal types ticked last time,
/// each by `MealType.key` (a seeded type's `builtInKey`, else its `uid`), never by name, which the cook
/// can change. The start day and the source are not remembered: a plan never silently starts in the
/// past. In the settings' suite under `plan_my_week_meals`, as Android's `unit_preferences`;
/// `UserDefaultsAppPreferences` implements it.
protocol PlanChoices: AnyObject {
    /// The type keys ticked last time, or nil when nothing was ever chosen (Dinner, then).
    var planMealKeys: [String]? { get set }
}

enum PlanChoicesFormat {
    static let key = "plan_my_week_meals"

    /// Stored comma-separated: a key is a lowercase word or a uid, never holding a comma.
    static func decode(_ text: String?) -> [String]? {
        guard let text else { return nil }
        var seen = Set<String>()
        let keys = text.split(separator: ",").map { String($0).kTrimmed }.filter { !$0.isEmpty && seen.insert($0).inserted }
        return keys.isEmpty ? nil : keys
    }

    static func encode(_ keys: [String]) -> String { keys.joined(separator: ",") }
}

/// What "Plan my week" remembers, in memory: what a container built for unit tests uses.
final class MemoryPlanChoices: PlanChoices {
    var planMealKeys: [String]?

    init(_ planMealKeys: [String]? = nil) { self.planMealKeys = planMealKeys }
}

/// The use-up log in memory: what a container built for unit tests uses.
final class MemoryUseUpLog: UseUpLog {
    var useUps: [Int64: Int64]

    init(_ useUps: [Int64: Int64] = [:]) {
        self.useUps = useUps
    }
}

/// Chef mode's seam onto the on-device model (#100). `FoundationModelsStepShortener` is the real
/// one (Apple's Foundation Models); tests use `FakeStepShortener`. Nothing else in the app
/// imports the model's framework.
protocol StepShortener: AnyObject {
    /// Whether this phone can write short steps, and for recipes in which languages.
    func support() async -> ChefSupport
    /// The model's short version of `step`, written in `language` (the recipe's, e.g. "en"), or
    /// nil when it can't write one right now. Unchecked: `ShortStepCheck` decides if it shows.
    func shorten(_ step: String, language: String) async -> String?
}

/// What Settings says about Chef mode on this phone.
enum ChefSupport: Equatable {
    /// It can write short steps for recipes in `languages` (codes such as "en").
    case available(Set<String>)
    /// Apple Intelligence is turned off.
    case notEnabled
    /// The model is still being set up (downloading).
    case notReady
    /// This phone can't run the on-device model.
    case unsupported

    func covers(_ language: String?) -> Bool {
        if case .available(let languages) = self, let language { return languages.contains(language) }
        return false
    }

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

/// Chef mode's short steps (#100): written on the device, checked, and cached.
protocol ShortStepRepository: AnyObject {
    func support() async -> ChefSupport
    /// `recipe`'s saved short steps, one per step (nil: show it as written), then every change.
    func observe(_ recipe: Recipe) -> AnyPublisher<[String?], Never>
    /// Writes the short steps `recipe` is missing, one at a time in order, each saved once
    /// `ShortStepCheck` has judged it, and drops rows for steps it no longer has. A step the model
    /// can't do right now is asked again next time; one it failed is not.
    func fill(_ recipe: Recipe) async
}

/// One snapshot of AppPreferences, as its `settings` publisher emits them.
struct AppSettings: Equatable {
    var unitSystem: UnitSystem = .asWritten
    var convertLiquids = false
    var temperatureUnit: TemperatureUnit = .asWritten
    var darkWhileCooking = false
    var expiryReminders = false
    var chefMode = false
    var amountsInSteps = false
    var recipeSort: RecipeSort = .recentlyViewed
    var recipesLayout: RecipesLayout = .rows
    var eveningReminder = true
    var eveningReminderMinute = MealReminders.eveningMinute
    var tonightReminder = false
    var tonightReminderMinute = MealReminders.tonightMinute
    var eveningReminderChosen = false
    var showTodayCard = true
    var todayCardDismissedDay: Int64?
}
