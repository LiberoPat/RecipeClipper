package com.example.recipeclipper.data.remote

import com.example.recipeclipper.data.model.ParseError
import com.example.recipeclipper.data.model.ParseResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A schema.org Recipe element that marks up nothing but its name: its own text is split as written
 * text is ([MicrodataRecipeParser], [RecipeTextSplitter]). The page is
 * `shared/fixtures/pages/microdata-cheesecakefactory-jambalaya-pasta.html`; iOS:
 * `MicrodataRecipeParserTests`, with the same expectations.
 */
class MicrodataWrittenRecipeTest {

    private fun page(name: String) =
        javaClass.getResourceAsStream("/pages/$name")!!.bufferedReader().use { it.readText() }

    private val cheesecakeUrl = "https://www.thecheesecakefactory.com/recipes/cajun-jambalaya-pasta"

    private fun recipe(body: String, lang: String = "en") = MicrodataRecipeParser.parse(
        "<html lang='$lang'><head></head><body>$body</body></html>", "https://x.example/r"
    )

    @Test fun `The Cheesecake Factory's recipe, marked up by name only, imports as written`() {
        val result = BlogPageParser.parse(page("microdata-cheesecakefactory-jambalaya-pasta.html"), cheesecakeUrl)
        val recipe = (result as ParseResult.Success).recipe

        assertEquals("Cajun Jambalaya Pasta", recipe.name)
        assertEquals(
            listOf(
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
            ),
            recipe.ingredients
        )
        assertEquals(5, recipe.instructions.size)
        assertTrue(recipe.instructions.first().startsWith("Heat the olive oil in a large sauté pan."))
        assertEquals(
            "Place the pasta into serving bowls. Spoon the jambalaya over the pasta. Garnish with a sprinkle of freshly chopped parsley.",
            recipe.instructions.last()
        )
        assertEquals("2", recipe.yield) // "Servings: 2", read as the splitter reads a labelled yield
        assertEquals(
            "https://www.thecheesecakefactory.com/sites/default/files/styles/full_width_xl/public/2021-09/" +
                "Recipe-Cajun-Jambalaya-Pasta%20.jpg?itok=bNgS9kNy",
            recipe.image
        )
        assertEquals("en", recipe.language)
        assertEquals(cheesecakeUrl, recipe.sourceUrl)
    }

    @Test fun `a line that is only a link is not a step`() {
        val r = recipe(
            """<article itemscope itemtype="https://schema.org/Recipe"><h1 itemprop="name">Toast</h1>
            <h4>Ingredients</h4><ul><li>2 slices bread</li><li>1 tbsp butter</li></ul>
            <h4>Directions</h4><ol><li>Toast the bread.</li><li>Butter it, see <a href="/b">our butter</a>.</li></ol>
            <div><a href="/recipes">View More Recipes</a></div>
            <form><textarea>Leave a comment</textarea><p>Your name</p></form>
            <aside><p>Sign up for our newsletter.</p></aside></article>"""
        )!!
        assertEquals(listOf("2 slices bread", "1 tbsp butter"), r.ingredients)
        assertEquals(listOf("Toast the bread.", "Butter it, see our butter."), r.instructions)
    }

    @Test fun `text not laid out as a recipe still finds nothing`() {
        assertNull(recipe("""<div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span>
            <p>We love toast with 2 slices of bread and butter. Toast it and eat it.</p></div>"""))
        assertNull(recipe("""<div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span>
            <h4>Ingredients</h4><ul><li>2 slices bread</li><li>1 tbsp butter</li></ul></div>"""))
        assertNull(recipe("""<div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span></div>"""))
        // Text outside the Recipe element is never read.
        assertNull(recipe("""<div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span></div>
            <h4>Ingredients</h4><ul><li>2 slices bread</li><li>1 tbsp butter</li></ul><h4>Directions</h4><ol><li>Toast.</li></ol>"""))
    }

    @Test fun `the page's own words, in its language, and a marked-up yield wins`() {
        val r = recipe(
            """<div itemscope itemtype="https://schema.org/Recipe"><h1 itemprop="name">Toast</h1>
            <meta itemprop="recipeYield" content="4 Portionen"><p>Für 2 Personen</p>
            <h3>Zutaten</h3><ul><li>2 Scheiben Brot</li><li>1 EL Butter</li></ul>
            <h3>Zubereitung</h3><ol><li>Das Brot toasten.</li><li>Mit Butter bestreichen.</li></ol></div>""",
            lang = "de"
        )!!
        assertEquals("de", r.language)
        assertEquals(listOf("2 Scheiben Brot", "1 EL Butter"), r.ingredients)
        assertEquals(listOf("Das Brot toasten.", "Mit Butter bestreichen."), r.instructions)
        assertEquals("4 Portionen", r.yield)
    }

    @Test fun `a page with a JSON-LD recipe is read from it, as before`() {
        val html = """<html><head><script type="application/ld+json">{"@type":"Recipe","name":"From JSON-LD",
            "recipeIngredient":["1 egg"],"recipeInstructions":"Boil."}</script></head><body>
            <div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span>
            <h4>Ingredients</h4><ul><li>2 slices bread</li><li>1 tbsp butter</li></ul>
            <h4>Directions</h4><ol><li>Toast.</li></ol></div></body></html>"""
        val recipe = (BlogPageParser.parse(html, "https://x.example/r") as ParseResult.Success).recipe
        assertEquals("From JSON-LD", recipe.name)
        assertEquals(listOf("1 egg"), recipe.ingredients)
    }

    @Test fun `a name-only Recipe that doesn't split stays NoRecipeFound, with the page for the model`() {
        val fetched = BlogPageParser.parsePage(
            """<html><body><div itemscope itemtype="https://schema.org/Recipe"><span itemprop="name">Toast</span>
            <p>Toast is lovely.</p></div></body></html>""", "https://x.example/r"
        )
        assertEquals(ParseResult.Error(ParseError.NoRecipeFound), fetched.result)
        assertEquals(listOf("Toast", "Toast is lovely."), fetched.page?.lines)
    }
}
