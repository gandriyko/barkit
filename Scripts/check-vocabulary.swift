// Self-check of BarKit/Vocabulary.swift. Usage:
//   cat BarKit/Vocabulary.swift Scripts/check-vocabulary.swift | swift -
let vocabulary = Vocabulary(parsing: """
# comment
  Kubernetes
DOKKA

дзецтейтіс => git status
ді ей => DA-
пі ар =>   PR
broken =>
 => nothing
""")
assert(vocabulary.terms == ["Kubernetes", "DOKKA"], "\(vocabulary.terms)")
assert(vocabulary.replacements.count == 4, "\(vocabulary.replacements)")
assert(vocabulary.apply(to: "Перевір Дзецтейтіс і пі ар") == "Перевір git status і PR")
assert(vocabulary.apply(to: "відкрий ді ей 1348") == "відкрий DA- 1348")
// Whole words only: "broken" inside "unbroken" stays; a rule to nothing removes the word.
assert(vocabulary.apply(to: "unbroken broken code") == "unbroken code")
// Several heard forms on one line, separated by commas; empty ones are skipped.
let forms = Vocabulary(parsing: "пуш, запуш,, пул request , => push")
assert(forms.replacements.map(\.heard) == ["пуш", "запуш", "пул request"], "\(forms.replacements)")
assert(forms.apply(to: "Запуш і пуш") == "push і push")
// $ and \ in the written text stay as they are.
assert(Vocabulary(parsing: "cost => $1\\n").apply(to: "the cost") == "the $1\\n")

// The prompt: built-in sentences, then terms; English gets the terms only.
let uk = vocabulary.prompt("uk")
assert(uk.text == Vocabulary.builtInUk + " Kubernetes, DOKKA.", uk.text)
assert(uk.dropped == 0)
assert(vocabulary.prompt("ru").text.hasPrefix(Vocabulary.builtInRu))
assert(vocabulary.prompt("en").text == "Kubernetes, DOKKA.", vocabulary.prompt("en").text)
// Over the limit: what doesn't fit is left out and counted.
let small = vocabulary.prompt("en", limit: 12)
assert(small.text == "Kubernetes." && small.dropped == 1, "\(small)")
assert(Vocabulary().prompt("en").text == "")

// A leading translate word, in any case and with punctuation after it, asks for a translation of the rest.
assert(Vocabulary.translateRequest("Англійською, привіт як справи") == "привіт як справи")
assert(Vocabulary.translateRequest("англійською це") == "це")
assert(Vocabulary.translateRequest("English: привіт") == "привіт")
assert(Vocabulary.translateRequest("Англійської перевірка 1") == "перевірка 1")
assert(Vocabulary.translateRequest("enlish Я запустив deploy") == "Я запустив deploy")
assert(Vocabulary.translateRequest("Англійська мова складна") == nil)
assert(Vocabulary.translateRequest("Englishman привіт") == nil)
assert(Vocabulary.translateRequest("Переведи задачу в статус QA") == nil)
assert(Vocabulary.translateRequest("Англійськоюю зламалась") == nil)
assert(Vocabulary.translateRequest("Скажи англійською це") == nil)
assert(Vocabulary.translateRequest("Англійською.") == nil)
assert(vocabulary.translatePrompt().contains("Terms the speaker uses: Kubernetes, DOKKA."))
assert(!Vocabulary().translatePrompt().contains("Terms"))
print("Vocabulary: OK")
