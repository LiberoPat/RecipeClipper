import XCTest
@testable import RecipeClipper

/// Port of Android's MicrodataRecipeParserTest: the same pages, the same expected results.
/// `jetpack` has the structure of a Smitten Kitchen page (WordPress's Jetpack recipe block, as
/// served in September 2026) with made-up text: the markup is what matters, and the repo is
/// public.
enum MicrodataFixtures {
    static let jetpackUrl = "https://blog.example/2026/09/tomato-soup/"

    static let jetpack = """
        <!doctype html><html><head>
        <meta property="og:image" content="https://img.example/soup.jpg?fit=1200%2C800&#038;ssl=1">
        </head><body>
        <header><a href="https://blog.example/" itemprop="url">Blog</a></header>
        <article><p>A long story about soup.</p>
        <div class="hrecipe h-recipe jetpack-recipe" itemscope itemtype="https://schema.org/Recipe">
        <h3 class="p-name jetpack-recipe-title" itemprop="name">Tomato Soup with Crispy Onions</h3>
        <ul class="jetpack-recipe-meta">
        <li class="jetpack-recipe-servings" itemprop="recipeYield"><strong>Servings: </strong>4, more as a side</li>
        <li class="jetpack-recipe-time"> <time itemprop="totalTime" datetime="P0DT0H50M0S"><strong>Time:</strong> <span class="time">50 minutes</span></time> </li>
        <li class="jetpack-recipe-print"><a href="#">Print</a></li>
        </ul>
        <div class="jetpack-recipe-content">
        <div class="jetpack-recipe-notes">Make it a day ahead if you like.</div>
        <div class="jetpack-recipe-ingredients"><ul>
        <li class="jetpack-recipe-ingredient" itemprop="recipeIngredient">2 pounds ripe tomatoes, halved</li>
        <li class="jetpack-recipe-ingredient" itemprop="recipeIngredient">1 red onion, thinly sliced</li>
        <li class="jetpack-recipe-ingredient" itemprop="recipeIngredient">Salt &amp; pepper</li>
        </ul></div>
        <div class="jetpack-recipe-directions e-instructions"><strong>Heat oven:</strong> To 350°F.</p>
        <p><strong>Make the soup:</strong> Grate the tomatoes [I use <a href="https://shop.example/grater">this</a>] and simmer for 20 minutes.</p>
        <p>Fry the onion until crisp, about 8 to 10 minutes.</p>
        </div></div></div>
        <p>Comments</p></article></body></html>
        """

    static let genericUrl = "https://bars.example/lemon-bars"

    static let generic = """
        <html><body>
        <div itemscope itemtype="http://schema.org/Recipe">
        <div itemprop="author" itemscope itemtype="http://schema.org/Person"><span itemprop="name">Jane Cook</span></div>
        <h1 itemprop="name">Lemon Bars</h1>
        <img itemprop="image" src="/img/lemon-bars.jpg">
        <meta itemprop="prepTime" content="PT15M">
        <span itemprop="recipeYield">16 bars</span>
        <ul><li itemprop="recipeIngredient">1 cup flour</li><li itemprop="recipeIngredient">2 lemons</li></ul>
        <ol>
        <li itemprop="recipeInstructions" itemscope itemtype="http://schema.org/HowToStep"><span itemprop="text">Heat the oven to 350°F.</span></li>
        <li itemprop="recipeInstructions" itemscope itemtype="http://schema.org/HowToStep"><span itemprop="text">Bake 25 minutes.</span></li>
        </ol>
        </div></body></html>
        """

    static let list = #"<div itemscope itemtype="https://schema.org/Thing https://schema.org/Recipe"><span itemprop="name">Toast</span><div itemprop="recipeInstructions"><ol><li>Slice the bread.</li><li>Toast it.</li></ol></div></div>"#
    static let unclosed = #"<div itemscope itemtype="https://schema.org/Recipe"><b itemprop="name">Pancakes</b><div itemprop="recipeInstructions"><p>Mix.<p>Rest 10 minutes.<p>Fry.</div></div>"#
    static let noName = #"<div itemscope itemtype="https://schema.org/Recipe"><span itemprop="recipeIngredient">1 egg</span></div>"#
    static let nameOnly = #"<div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Nothing</span></div>"#
    static let notARecipe = #"<div itemscope itemtype="https://schema.org/Article"><span itemprop="name">News</span><span itemprop="recipeIngredient">1 egg</span></div>"#
    static let deep = #"<div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Deep</span><div itemprop="recipeInstructions">"#
        + String(repeating: "<div>", count: 5_000) + "Stir." + String(repeating: "</div>", count: 5_000) + "</div></div>"
}

final class MicrodataRecipeParserTests: XCTestCase {

    private func parse(_ html: String, _ url: String = "https://x.example/r") -> Recipe? {
        MicrodataRecipeParser.parse(html: html, sourceUrl: url)
    }

    func testAJetpackRecipeBlockIsReadStepsFromTheDirectionsDiv() throws {
        let recipe = try XCTUnwrap(parse(MicrodataFixtures.jetpack, MicrodataFixtures.jetpackUrl))

        XCTAssertEqual(recipe.name, "Tomato Soup with Crispy Onions")
        XCTAssertEqual(recipe.ingredients, ["2 pounds ripe tomatoes, halved", "1 red onion, thinly sliced", "Salt & pepper"])
        XCTAssertEqual(recipe.instructions, [
            "Heat oven: To 350°F.", // bare text before the first <p>: the step a per-<p> reading loses
            "Make the soup: Grate the tomatoes [I use this] and simmer for 20 minutes.",
            "Fry the onion until crisp, about 8 to 10 minutes.",
        ])
        XCTAssertEqual(recipe.yield, "Servings: 4, more as a side")
        XCTAssertEqual(recipe.totalTime, "50m")
        XCTAssertNil(recipe.prepTime)
        XCTAssertNil(recipe.cookTime)
        XCTAssertEqual(recipe.image, "https://img.example/soup.jpg?fit=1200%2C800&ssl=1") // og:image, entity decoded
        XCTAssertEqual(recipe.sourceUrl, MicrodataFixtures.jetpackUrl)
    }

    func testTheNotesAndThePageAroundTheBlockAreLeftOut() throws {
        let recipe = try XCTUnwrap(parse(MicrodataFixtures.jetpack, MicrodataFixtures.jetpackUrl))
        let everything = recipe.instructions + recipe.ingredients
        XCTAssertEqual(everything.filter { $0.contains("day ahead") || $0.contains("story") || $0.contains("Comments") }, [])
    }

    func testStandardMicrodataIsReadAndANestedAuthorsNameIsNotTheRecipes() throws {
        let recipe = try XCTUnwrap(parse(MicrodataFixtures.generic, MicrodataFixtures.genericUrl))

        XCTAssertEqual(recipe.name, "Lemon Bars")
        XCTAssertEqual(recipe.image, "https://bars.example/img/lemon-bars.jpg") // relative src made absolute
        XCTAssertEqual(recipe.prepTime, "15m")
        XCTAssertEqual(recipe.yield, "16 bars")
        XCTAssertEqual(recipe.ingredients, ["1 cup flour", "2 lemons"])
        XCTAssertEqual(recipe.instructions, ["Heat the oven to 350°F.", "Bake 25 minutes."])
    }

    func testPlainListStepsSplitOnePerItemAndASecondItemtypeIsFine() throws {
        let recipe = try XCTUnwrap(parse(MicrodataFixtures.list))
        XCTAssertEqual(recipe.name, "Toast")
        XCTAssertEqual(recipe.ingredients, [])
        XCTAssertEqual(recipe.instructions, ["Slice the bread.", "Toast it."])
    }

    func testUnclosedParagraphsAreStillSeparateSteps() throws {
        XCTAssertEqual(try XCTUnwrap(parse(MicrodataFixtures.unclosed)).instructions, ["Mix.", "Rest 10 minutes.", "Fry."])
    }

    func testNoNameNothingToCookOrNoRecipeItemGivesNothing() {
        XCTAssertNil(parse(MicrodataFixtures.noName))
        XCTAssertNil(parse(MicrodataFixtures.nameOnly))
        XCTAssertNil(parse(MicrodataFixtures.notARecipe))
        XCTAssertNil(parse("<html><body><p>Just a story.</p></body></html>"))
    }

    func testDeeplyNestedStepsDontOverflowTheStack() throws {
        XCTAssertEqual(try XCTUnwrap(parse(MicrodataFixtures.deep)).instructions, ["Stir."])
    }

    // MARK: - Through BlogRecipeSource

    func testAPageWithOnlyMicrodataIsReadThroughTheFallback() {
        let result = BlogRecipeSource.parse(html: MicrodataFixtures.jetpack, url: MicrodataFixtures.jetpackUrl)
        guard case .success(let recipe) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(recipe.name, "Tomato Soup with Crispy Onions")
    }

    func testJsonLdWinsOverMicrodataOnAPageWithBoth() {
        let html = MicrodataFixtures.jetpack.replacingOccurrences(
            of: "</head>",
            with: #"<script type="application/ld+json">{"@type":"Recipe","name":"From JSON-LD","recipeIngredient":["1 egg"]}</script></head>"#
        )
        guard case .success(let recipe) = BlogRecipeSource.parse(html: html, url: MicrodataFixtures.jetpackUrl) else {
            return XCTFail("no recipe")
        }
        XCTAssertEqual(recipe.name, "From JSON-LD")
    }

    func testTheImageIsTheFirstWebImageNeverAnAddressOnTheDevice() {
        func page(_ images: String, og: String = "") -> String {
            """
            <html><head>\(og)</head><body>
            <div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span>
            \(images)<span itemprop="recipeIngredient">1 slice bread</span></div></body></html>
            """
        }
        let og = #"<meta property="og:image" content="https://img.example/og.jpg">"#

        // A lazy loader's placeholder gives way to the next image, or to og:image.
        XCTAssertEqual(
            parse(page(#"<meta itemprop="image" content="data:image/gif;base64,R0lGOD"><img itemprop="image" src="https://img.example/toast.jpg">"#))?.image,
            "https://img.example/toast.jpg"
        )
        XCTAssertEqual(parse(page(#"<meta itemprop="image" content="file:///data/x.db">"#, og: og))?.image, "https://img.example/og.jpg")
        XCTAssertNotNil(parse(page(#"<meta itemprop="image" content="content://media/external/images/media/1">"#)))
        XCTAssertNil(parse(page(#"<meta itemprop="image" content="content://media/external/images/media/1">"#))?.image)
        XCTAssertNil(parse(page("", og: #"<meta property="og:image" content="file:///data/x.db">"#))?.image)
    }

    // MARK: - A Recipe element that marks up only its name: its text, split as written text
    // (Android's MicrodataWrittenRecipeTest, case for case; the page is
    // shared/fixtures/pages/microdata-cheesecakefactory-jambalaya-pasta.html).

    private func written(_ body: String, lang: String = "en") -> Recipe? {
        parse("<html lang='\(lang)'><head></head><body>\(body)</body></html>")
    }

    func testTheCheesecakeFactorysRecipeMarkedUpByNameOnlyImportsAsWritten() throws {
        let url = "https://www.thecheesecakefactory.com/recipes/cajun-jambalaya-pasta"
        let result = BlogRecipeSource.parse(html: try pageFixture("microdata-cheesecakefactory-jambalaya-pasta"), url: url)
        guard case .success(let recipe) = result else { return XCTFail("\(result)") }

        XCTAssertEqual(recipe.name, "Cajun Jambalaya Pasta")
        XCTAssertEqual(recipe.ingredients, [
            "2 fz. Olive Oil",
            "1 lb. Boneless/Skinless Chicken Breasts, cut into 1\" pieces",
            "2 Tbls. Cajun Spice Blend",
            "4 oz. Red, Yellow, Green Peppers, cut into thin strips",
            "4 oz. Red Onions, cut into thin strips",
            "6 oz. Shrimp (shells, tails, and veins removed)",
            "1 Tbl. Blanched Garlic, minced",
            "2 tsps. Cajun Spice Blend",
            "1/2 tsp. Kosher Salt",
            "1/4 tsp. Ground Black Pepper",
            "4 oz. Roma Tomatoes, diced 1\" pieces",
            "1-1/2 cups Spicy Chicken-Seafood Broth",
            "1 Tbl. Chopped Parsley",
            "1 lb. Linguini Pasta (fresh)",
        ])
        XCTAssertEqual(recipe.instructions.count, 5)
        XCTAssertTrue(recipe.instructions.first?.hasPrefix("Heat the olive oil in a large sauté pan.") == true)
        XCTAssertEqual(
            recipe.instructions.last,
            "Place the pasta into serving bowls. Spoon the jambalaya over the pasta. Garnish with a sprinkle of freshly chopped parsley."
        )
        XCTAssertEqual(recipe.yield, "2") // "Servings: 2", read as the splitter reads a labelled yield
        XCTAssertEqual(
            recipe.image,
            "https://www.thecheesecakefactory.com/sites/default/files/styles/full_width_xl/public/2021-09/"
                + "Recipe-Cajun-Jambalaya-Pasta%20.jpg?itok=bNgS9kNy"
        )
        XCTAssertEqual(recipe.language, "en")
        XCTAssertEqual(recipe.sourceUrl, url)
    }

    func testALineThatIsOnlyALinkIsNotAStep() throws {
        let recipe = try XCTUnwrap(written("""
            <article itemscope itemtype="https://schema.org/Recipe"><h1 itemprop="name">Toast</h1>
            <h4>Ingredients</h4><ul><li>2 slices bread</li><li>1 tbsp butter</li></ul>
            <h4>Directions</h4><ol><li>Toast the bread.</li><li>Butter it, see <a href="/b">our butter</a>.</li></ol>
            <div><a href="/recipes">View More Recipes</a></div>
            <form><textarea>Leave a comment</textarea><p>Your name</p></form>
            <aside><p>Sign up for our newsletter.</p></aside></article>
            """))
        XCTAssertEqual(recipe.ingredients, ["2 slices bread", "1 tbsp butter"])
        XCTAssertEqual(recipe.instructions, ["Toast the bread.", "Butter it, see our butter."])
    }

    func testTextNotLaidOutAsARecipeStillFindsNothing() {
        XCTAssertNil(written("""
            <div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span>
            <p>We love toast with 2 slices of bread and butter. Toast it and eat it.</p></div>
            """))
        XCTAssertNil(written("""
            <div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span>
            <h4>Ingredients</h4><ul><li>2 slices bread</li><li>1 tbsp butter</li></ul></div>
            """))
        XCTAssertNil(written(#"<div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span></div>"#))
        // Text outside the Recipe element is never read.
        XCTAssertNil(written("""
            <div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span></div>
            <h4>Ingredients</h4><ul><li>2 slices bread</li><li>1 tbsp butter</li></ul><h4>Directions</h4><ol><li>Toast.</li></ol>
            """))
    }

    func testThePagesOwnWordsInItsLanguageAndAMarkedUpYieldWins() throws {
        let recipe = try XCTUnwrap(written("""
            <div itemscope itemtype="https://schema.org/Recipe"><h1 itemprop="name">Toast</h1>
            <meta itemprop="recipeYield" content="4 Portionen"><p>Für 2 Personen</p>
            <h3>Zutaten</h3><ul><li>2 Scheiben Brot</li><li>1 EL Butter</li></ul>
            <h3>Zubereitung</h3><ol><li>Das Brot toasten.</li><li>Mit Butter bestreichen.</li></ol></div>
            """, lang: "de"))
        XCTAssertEqual(recipe.language, "de")
        XCTAssertEqual(recipe.ingredients, ["2 Scheiben Brot", "1 EL Butter"])
        XCTAssertEqual(recipe.instructions, ["Das Brot toasten.", "Mit Butter bestreichen."])
        XCTAssertEqual(recipe.yield, "4 Portionen")
    }

    func testAPageWithAJsonLdRecipeIsReadFromItAsBefore() {
        let html = """
            <html><head><script type="application/ld+json">{"@type":"Recipe","name":"From JSON-LD",
            "recipeIngredient":["1 egg"],"recipeInstructions":"Boil."}</script></head><body>
            <div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span>
            <h4>Ingredients</h4><ul><li>2 slices bread</li><li>1 tbsp butter</li></ul>
            <h4>Directions</h4><ol><li>Toast.</li></ol></div></body></html>
            """
        guard case .success(let recipe) = BlogRecipeSource.parse(html: html, url: "https://x.example/r") else {
            return XCTFail("no recipe")
        }
        XCTAssertEqual(recipe.name, "From JSON-LD")
        XCTAssertEqual(recipe.ingredients, ["1 egg"])
    }

    func testANameOnlyRecipeThatDoesntSplitStaysNoRecipeFoundWithThePageForTheModel() {
        let fetched = BlogRecipeSource.parsePage(html: """
            <html><body><div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span>
            <p>Toast is lovely.</p></div></body></html>
            """, url: "https://x.example/r")
        guard case .error(.noRecipeFound) = fetched.result else { return XCTFail("\(fetched.result)") }
        XCTAssertEqual(fetched.page?.lines, ["Toast", "Toast is lovely."])
    }
}
