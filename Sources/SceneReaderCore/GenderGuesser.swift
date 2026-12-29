import Foundation

/// A best guess used only to pick a voice; the user can always change it.
public enum GenderGuesser {

    static func words(_ s: String) -> [String] {
        s.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !($0.isLetter || $0 == "'") }.map(String.init)
    }

    private static let femaleTerms: Set<String> = [
        "mother", "mom", "mum", "mama", "mamma", "daughter", "sister", "wife", "widow", "aunt",
        "niece", "grandmother", "grandma", "granny", "woman", "girl", "lady", "queen", "princess",
        "duchess", "countess", "mrs", "miss", "ms", "madame", "madam", "maid", "maiden",
        "mistress", "nurse", "bride", "actress", "waitress", "hostess", "governess", "heroine",
        "stepmother", "stepdaughter", "female", "she", "her", "housewife", "nun", "witch",
    ]
    private static let maleTerms: Set<String> = [
        "father", "dad", "papa", "son", "brother", "husband", "widower", "uncle", "nephew",
        "grandfather", "grandpa", "man", "boy", "lord", "king", "prince", "duke", "count",
        "earl", "mr", "sir", "monsieur", "gentleman", "butler", "manservant", "groom", "actor",
        "waiter", "host", "hero", "stepfather", "stepson", "male", "he", "his", "him",
        "friar", "monk", "fellow", "guy", "businessman",
    ]
    private static let relationPrepositions: Set<String> = ["to", "of", "with", "for", "by", "from"]
    private static let determiners: Set<String> = ["the", "a", "an", "his", "her", "their"]

    private static let femaleNames: Set<String> = Set("""
    abigail ada adela agnes alice alison amanda amelia amy anastasia andrea angela anita ann
    anna anne annie antigone april arkadina audrey ava barbara beatrice beatrix becky bella
    belle bernarda bertha beth betty bianca blanche bonnie brenda bridget brooke camille carla
    carmen carol caroline carrie catherine cathy cecily celia charlotte cheryl chloe christina
    christine cindy claire clara clarissa claudia cleopatra colleen connie constance cordelia
    cressida cynthia daisy dawn deborah debra delia denise desdemona diana diane dolly donna
    dora doris dorothy edith edna eileen elaine eleanor elena elisa elise eliza elizabeth ella
    ellen elsa elsie emilia emily emma erica erin esther ethel eva eve evelyn faith fanny fay
    fiona flora florence frances gabriella gail georgia geraldine gertrude gillian gina ginny
    gladys gloria goneril grace greta gretchen gwen gwendolen hannah harriet hazel heather
    hedda heidi helen helena henrietta hermia hermione hero hilda holly honey hope ida imogen
    ines ingrid irene irina iris isabel isabella isadora ivy jackie jacqueline jane janet
    janice jasmine jean jeanne jennifer jenny jessica jill joan joanna jocasta josephine joyce
    juanita judith judy julia juliet julie june karen kate katharina katherine kathleen kathy
    katie kay kim kirsten kitty kristin laura lauren laurel leah lena leslie lillian lily linda
    lisa liz liza lois lola lorraine louisa louise lucia lucille lucy luisa lydia lynn mabel
    madeline madge mae maggie mamie marcia margaret margie maria marian marianne marie marilyn
    marina marjorie marlene martha martina mary masha matilda maude maureen maxine may medea
    megan meg melanie melissa mercedes meredith mia michelle mildred millie minnie miranda
    miriam molly mona monica muriel myra myrtle nadine nan nancy naomi natalie natasha nell
    nellie nerissa nicole nina nora norma octavia olga olive olivia ophelia paige pam pamela
    pat patricia paula pauline pearl peg peggy penelope penny phoebe phyllis polly portia
    priscilla prudence rachel ramona rebecca regan regina renee rhoda rita roberta robin
    rosa rosalind rose rosemary rosie roxane ruby ruth sabina sadie sally sara sarah selma
    sharon sheila shelby shirley sofia sonia sonya sophia sophie stacy stella stephanie sue
    susan susanna suzanne sybil sylvia tabitha tamara tammy tanya teresa terry tess thelma
    theresa tina titania toni tracy trudy ursula valerie vanessa vera verna veronica vicki
    victoria viola violet virginia vivian wanda wendy wilma winifred winnie yelena yvette
    yvonne zelda zoe
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static let maleNames: Set<String> = Set("""
    aaron abe abraham adam adrian al alan albert alceste alec alex alexander alfred algernon
    allan alonso alvin amos andre andrew andrey andy angelo anthony antonio archie arnold art
    arthur astrov austin banquo barney barry bart bartholomew ben benedick benjamin bernard
    bert biff bill billy bob bobby boris brad bradley brandon brendan brian brick bruce bruno
    bryan bud buddy burt byron caesar caleb calvin carl carlos cassio cecil charles charley
    charlie chasuble chris christian christopher chuck claude claudio claudius clarence clay
    clifford clint clyde cody colin conrad corey cornelius craig creon curtis cyril cyrano dale
    damon dan daniel danny dave david dean dennis derek dick dirk dominic don donald donnie
    doug douglas drew duane duke duncan dustin dwight dylan earl ed eddie edgar edmund edward
    edwin eli elias elliot elmer elwood emil emmett eric ernest ernie ethan eugene evan everett
    felix ferdinand fernando floyd francis francisco frank franklin fred freddie frederick
    gabriel gary gavin gene geoffrey george gerald gil gilbert glen glenn gordon graham grant
    greg gregory gremio guildenstern gus guy haemon hal hamlet hank hap happy harold harry
    harvey hector henry herb herbert herman homer horace horatio howard hubert hugh hugo iago
    ian ira irving isaac ivan jack jacob jake james jamie jason jasper jay jed jeff jeffrey
    jeremy jerome jerry jesse jim jimmy joe joel joey john johnny jonathan jordan jose joseph
    josh joshua juan julian julius justin karl keith ken kenneth kent kevin kirk kurt kyle
    laertes lamar lance larry laurence lawrence lear lee leo leon leonard leonato leroy les
    lester lewis liam linus lionel lloyd logan lonny lou louis lucas lucio lucius luke luther
    lyle lysander macbeth macduff malcolm malvolio manny manuel marc marcus mark marshall
    martin marvin mason matt matthew maurice max maxwell melvin mercutio merriman michael
    mick mickey miguel mike miles milo milton mitch mitchell morris mortimer moses murray
    nate nathan nathaniel neal ned neil nelson nicholas nick nigel noah noel norman oberon
    oedipus oliver orlando orsino oscar othello otto owen pablo paris pat patrick paul pedro
    percy perry pete peter phil philip phillip pierre polonius prospero quentin quincy ralph
    ramon randall randy ray raymond reggie reginald rex ricardo richard rick ricky rob robert
    roberto rocco rod roderigo rodney roger roland rollo roman romeo ron ronald rory rosencrantz
    ross roy ruben rudolph rudy rufus russ russell ryan sal sam sammy samuel saul scott sean
    sebastian seth seymour shane shaun sheldon sherman sidney simon sol solomon spencer stan
    stanley stefan stephen steve steven stuart ted teddy terence thaddeus theo theodore theseus
    thomas tim timmy timothy tiresias tobias toby todd tom tommy tony travis trevor trigorin
    troy truman tybalt tyler tyrone ulysses vance vanya vernon victor vincent vinnie virgil
    vladimir wade wallace walt walter warren wayne wendell wesley wilbur wiley will willard
    william willie willy wilson winston wolfgang woody worthing xavier zachary
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static func term(_ w: String) -> Gender? {
        if femaleTerms.contains(w) { return .female }
        if maleTerms.contains(w) { return .male }
        return nil
    }

    /// First gendered word that describes the character rather than a relation:
    /// in "friend to the Queen" the word "Queen" is about someone else.
    private static func fromDescription(_ about: String) -> Gender? {
        let w = words(about)
        let pronouns: Set<String> = ["he", "she", "his", "her", "him"]
        for (i, word) in w.enumerated() where !pronouns.contains(word) {
            var j = i - 1
            // Skip back over a determiner and one possessive ("to Hamlet's").
            while j >= 0, determiners.contains(w[j]) || w[j].hasSuffix("'s") { j -= 1 }
            if j >= 0, relationPrepositions.contains(w[j]) { continue }
            if let g = term(word) { return g }
        }
        return nil
    }

    public static func guess(name: String, about: String = "", directions: [String] = []) -> Gender {
        if let g = fromDescription(about) { return g }

        let parts = words(name)
        for p in parts { if let g = term(p) { return g } }
        for p in parts {
            if femaleNames.contains(p) { return .female }
            if maleNames.contains(p) { return .male }
        }

        // Pronouns in stage directions that begin with this character's name,
        // e.g. "Alex takes off her coat."
        let target = name.lowercased()
        var female = 0, male = 0
        for d in directions {
            let text = d.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "([ "))
            guard text.hasPrefix(target) else { continue }
            let first = text.prefix { !".!?;".contains($0) }
            for w in words(String(first)) {
                if w == "her" || w == "she" || w == "herself" { female += 1 }
                if w == "his" || w == "he" || w == "himself" { male += 1 }
            }
        }
        if female != male { return female > male ? .female : .male }
        return .unknown
    }
}
