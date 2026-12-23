import CoreGraphics
import Foundation

// Maths in a reply: the signs and names that are known, each with how it is read aloud. Kept as plain tables read once,
// so a name listed twice cannot trap at launch.

nonisolated struct MathSymbol: Sendable {
    var text: String
    var kind: MathClass
    var say: String
    var greek = false
}

nonisolated enum MathSymbols {
    /// name, sign, class (o ordinary, g Greek letter, b binary, r relation, O opens, C closes, p punctuation), words.
    private static let table = """
    alpha α g alpha
    beta β g beta
    gamma γ g gamma
    delta δ g delta
    epsilon ϵ g epsilon
    varepsilon ε g epsilon
    zeta ζ g zeta
    eta η g eta
    theta θ g theta
    vartheta ϑ g theta
    iota ι g iota
    kappa κ g kappa
    varkappa ϰ g kappa
    lambda λ g lambda
    mu μ g mu
    nu ν g nu
    xi ξ g xi
    omicron ο g omicron
    pi π g pi
    varpi ϖ g pi
    rho ρ g rho
    varrho ϱ g rho
    sigma σ g sigma
    varsigma ς g sigma
    tau τ g tau
    upsilon υ g upsilon
    phi ϕ g phi
    varphi φ g phi
    chi χ g chi
    psi ψ g psi
    omega ω g omega
    Gamma Γ g capital gamma
    Delta Δ g capital delta
    Theta Θ g capital theta
    Lambda Λ g capital lambda
    Xi Ξ g capital xi
    Pi Π g capital pi
    Sigma Σ g capital sigma
    Upsilon Υ g capital upsilon
    Phi Φ g capital phi
    Psi Ψ g capital psi
    Omega Ω g capital omega
    pm ± b plus or minus
    mp ∓ b minus or plus
    times × b times
    div ÷ b divided by
    cdot ⋅ b times
    ast ∗ b star
    star ⋆ b star
    circ ∘ b composed with
    bullet ∙ b dot
    oplus ⊕ b direct sum
    ominus ⊖ b circled minus
    otimes ⊗ b tensor
    oslash ⊘ b circled slash
    odot ⊙ b circled dot
    cup ∪ b union
    cap ∩ b intersection
    uplus ⊎ b disjoint union
    sqcup ⊔ b join
    sqcap ⊓ b meet
    vee ∨ b or
    lor ∨ b or
    wedge ∧ b and
    land ∧ b and
    setminus ∖ b minus the set
    smallsetminus ∖ b minus the set
    wr ≀ b wreath product
    amalg ⨿ b coproduct
    dagger † b dagger
    ddagger ‡ b double dagger
    diamond ⋄ b diamond
    ltimes ⋉ b left semidirect product
    rtimes ⋊ b right semidirect product
    triangleleft ◁ b triangle left
    triangleright ▷ b triangle right
    leq ≤ r is less than or equal to
    le ≤ r is less than or equal to
    leqslant ⩽ r is less than or equal to
    geq ≥ r is greater than or equal to
    ge ≥ r is greater than or equal to
    geqslant ⩾ r is greater than or equal to
    lt < r is less than
    gt > r is greater than
    neq ≠ r is not equal to
    ne ≠ r is not equal to
    ll ≪ r is much less than
    gg ≫ r is much greater than
    equiv ≡ r is equivalent to
    approx ≈ r is approximately
    approxeq ≊ r is approximately
    cong ≅ r is congruent to
    sim ∼ r is distributed as
    simeq ≃ r is similar to
    propto ∝ r is proportional to
    asymp ≍ r is asymptotic to
    doteq ≐ r approaches
    coloneqq ≔ r is defined as
    triangleq ≜ r is defined as
    in ∈ r in
    notin ∉ r not in
    ni ∋ r contains
    owns ∋ r contains
    subset ⊂ r is a subset of
    supset ⊃ r contains
    subseteq ⊆ r is a subset of or equal to
    supseteq ⊇ r contains or equals
    subsetneq ⊊ r is a proper subset of
    supsetneq ⊋ r properly contains
    nsubseteq ⊈ r is not a subset of
    sqsubseteq ⊑ r is below or equal to
    sqsupseteq ⊒ r is above or equal to
    prec ≺ r precedes
    succ ≻ r succeeds
    preceq ⪯ r precedes or equals
    succeq ⪰ r succeeds or equals
    mid ∣ r divides
    nmid ∤ r does not divide
    parallel ∥ r is parallel to
    nparallel ∦ r is not parallel to
    perp ⊥ r is perpendicular to
    vdash ⊢ r proves
    dashv ⊣ r is left adjoint to
    models ⊨ r models
    vDash ⊨ r models
    bowtie ⋈ r joined with
    smile ⌣ r smile
    frown ⌢ r frown
    therefore ∴ r therefore
    because ∵ r because
    to → r to
    rightarrow → r to
    longrightarrow ⟶ r to
    leftarrow ← r from
    gets ← r from
    longleftarrow ⟵ r from
    leftrightarrow ↔ r if and only if
    longleftrightarrow ⟷ r if and only if
    Rightarrow ⇒ r implies
    implies ⟹ r implies
    Longrightarrow ⟹ r implies
    Leftarrow ⇐ r is implied by
    impliedby ⟸ r is implied by
    Longleftarrow ⟸ r is implied by
    Leftrightarrow ⇔ r if and only if
    iff ⟺ r if and only if
    Longleftrightarrow ⟺ r if and only if
    mapsto ↦ r maps to
    longmapsto ⟼ r maps to
    hookrightarrow ↪ r embeds in
    hookleftarrow ↩ r embeds from
    uparrow ↑ r up arrow
    downarrow ↓ r down arrow
    updownarrow ↕ r up and down arrow
    Uparrow ⇑ r double up arrow
    Downarrow ⇓ r double down arrow
    nearrow ↗ r increasing to
    searrow ↘ r decreasing to
    swarrow ↙ r down left arrow
    nwarrow ↖ r up left arrow
    rightharpoonup ⇀ r converges weakly to
    leftharpoonup ↼ r left harpoon
    rightleftharpoons ⇌ r is in equilibrium with
    leadsto ⇝ r leads to
    rightsquigarrow ⇝ r leads to
    twoheadrightarrow ↠ r maps onto
    nrightarrow ↛ r does not go to
    nRightarrow ⇏ r does not imply
    infty ∞ o infinity
    partial ∂ o partial
    nabla ∇ o del
    forall ∀ o for all
    exists ∃ o there exists
    nexists ∄ o there does not exist
    emptyset ∅ o the empty set
    varnothing ∅ o the empty set
    neg ¬ o not
    lnot ¬ o not
    top ⊤ o top
    bot ⊥ o bottom
    angle ∠ o angle
    measuredangle ∡ o angle
    triangle △ o triangle
    square □ o square
    Box □ o box
    blacksquare ■ o end of proof
    qed ■ o end of proof
    lozenge ◊ o diamond
    clubsuit ♣ o clubs
    diamondsuit ♢ o diamonds
    heartsuit ♡ o hearts
    spadesuit ♠ o spades
    checkmark ✓ o check
    hbar ℏ o h bar
    hslash ℏ o h bar
    ell ℓ o l
    wp ℘ o p
    Re ℜ o the real part of
    Im ℑ o the imaginary part of
    aleph ℵ o aleph
    beth ℶ o beth
    imath 𝚤 o i
    jmath 𝚥 o j
    prime ′ o prime
    backprime ‵ o back prime
    degree ° o degrees
    ldots … i dot dot dot
    dots … i dot dot dot
    dotsc … i dot dot dot
    dotso … i dot dot dot
    cdots ⋯ i dot dot dot
    dotsb ⋯ i dot dot dot
    dotsm ⋯ i dot dot dot
    dotsi ⋯ i dot dot dot
    vdots ⋮ o and so on down
    ddots ⋱ i and so on
    colon : p colon
    cdotp ⋅ p dot
    % % o percent
    $ $ o dollars
    & & o and
    # # o number
    _ _ o underscore
    { { O open brace
    } } C close brace
    lbrace { O open brace
    rbrace } C close brace
    lbrack [ O open bracket
    rbrack ] C close bracket
    langle ⟨ O open angle bracket
    rangle ⟩ C close angle bracket
    lfloor ⌊ O the floor of
    rfloor ⌋ C end floor
    lceil ⌈ O the ceiling of
    rceil ⌉ C end ceiling
    lvert | O open bar
    rvert | C close bar
    lVert ‖ O open double bar
    rVert ‖ C close double bar
    vert | o bar
    Vert ‖ o double bar
    | ‖ o double bar
    backslash \\ o backslash
    slash / o slash
    S § o section
    P ¶ o paragraph
    pounds £ o pounds
    euro € o euros
    copyright © o copyright
    """

    static let commands: [String: MathSymbol] = {
        var out: [String: MathSymbol] = [:]
        for line in table.components(separatedBy: "\n") {
            let parts = line.split(separator: " ", maxSplits: 3).map(String.init)
            guard parts.count == 4 else { continue }
            let kinds: [String: MathClass] = ["b": .bin, "r": .rel, "O": .open, "C": .close, "p": .punct, "i": .inner]
            out[parts[0]] = MathSymbol(text: parts[1], kind: kinds[parts[2]] ?? .ord, say: parts[3], greek: parts[2] == "g")
        }
        return out
    }()

    /// The same signs typed as themselves ("≤").
    static let byText: [String: MathSymbol] = {
        var out: [String: MathSymbol] = [:]
        for (name, symbol) in commands.sorted(by: { $0.key < $1.key }) where !symbol.greek && name != "vert" && out[symbol.text] == nil {
            out[symbol.text] = symbol
        }
        return out
    }()

    static let greekNames: [Character: String] = {
        var out: [Character: String] = [:]
        for symbol in commands.values where symbol.greek { if let c = symbol.text.first { out[c] = symbol.say } }
        return out
    }()

    /// Signs on the keyboard.
    static let characters: [Character: MathSymbol] = [
        "+": MathSymbol(text: "+", kind: .bin, say: "plus"),
        "-": MathSymbol(text: "−", kind: .bin, say: "minus"),
        "−": MathSymbol(text: "−", kind: .bin, say: "minus"),
        "–": MathSymbol(text: "−", kind: .bin, say: "minus"),
        "*": MathSymbol(text: "∗", kind: .bin, say: "times"),
        "·": MathSymbol(text: "⋅", kind: .bin, say: "times"),
        "/": MathSymbol(text: "/", kind: .ord, say: "over"),
        "=": MathSymbol(text: "=", kind: .rel, say: "equals"),
        "<": MathSymbol(text: "<", kind: .rel, say: "is less than"),
        ">": MathSymbol(text: ">", kind: .rel, say: "is greater than"),
        ":": MathSymbol(text: ":", kind: .rel, say: "colon"),
        ",": MathSymbol(text: ",", kind: .punct, say: ","),
        ";": MathSymbol(text: ";", kind: .punct, say: ";"),
        "!": MathSymbol(text: "!", kind: .close, say: "factorial"),
        "?": MathSymbol(text: "?", kind: .close, say: "?"),
        "(": MathSymbol(text: "(", kind: .open, say: "open paren"),
        ")": MathSymbol(text: ")", kind: .close, say: "close paren"),
        "[": MathSymbol(text: "[", kind: .open, say: "open bracket"),
        "]": MathSymbol(text: "]", kind: .close, say: "close bracket"),
        "|": MathSymbol(text: "|", kind: .ord, say: "bar"),
        ".": MathSymbol(text: ".", kind: .ord, say: "."),
        "%": MathSymbol(text: "%", kind: .ord, say: "percent"),
        "@": MathSymbol(text: "@", kind: .ord, say: "at"),
        "\"": MathSymbol(text: "″", kind: .ord, say: "double prime"),
    ]

    static let delimiters: [String: String] = [
        "(": "(", ")": ")", "[": "[", "]": "]", "|": "|", "/": "/", ".": "", "<": "⟨", ">": "⟩", "‖": "‖", "⟨": "⟨", "⟩": "⟩",
        "\\{": "{", "\\}": "}", "\\lbrace": "{", "\\rbrace": "}", "\\lbrack": "[", "\\rbrack": "]", "\\|": "‖",
        "\\vert": "|", "\\lvert": "|", "\\rvert": "|", "\\Vert": "‖", "\\lVert": "‖", "\\rVert": "‖",
        "\\langle": "⟨", "\\rangle": "⟩", "\\lfloor": "⌊", "\\rfloor": "⌋", "\\lceil": "⌈", "\\rceil": "⌉",
        "\\backslash": "\\", "\\uparrow": "↑", "\\downarrow": "↓", "\\updownarrow": "↕", "\\Uparrow": "⇑", "\\Downarrow": "⇓",
    ]

    static let spaces: [String: CGFloat] = [
        ",": 3.0 / 18, "thinspace": 3.0 / 18, ":": 4.0 / 18, ">": 4.0 / 18, "medspace": 4.0 / 18, ";": 5.0 / 18, "thickspace": 5.0 / 18,
        "!": -3.0 / 18, "negthinspace": -3.0 / 18, " ": 0.28, "\n": 0.28, "space": 0.28, "nobreakspace": 0.28, "enspace": 0.5, "enskip": 0.5,
        "quad": 1, "qquad": 2, "hfill": 1,
    ]

    static let accents: [String: MathAccent] = [
        "hat": .hat, "widehat": .widehat, "bar": .bar, "vec": .vec, "dot": .dot, "ddot": .ddot, "dddot": .dddot, "tilde": .tilde,
        "widetilde": .widetilde, "check": .check, "breve": .breve, "acute": .acute, "grave": .grave, "mathring": .ring,
        "overline": .overline, "underline": .underline, "overrightarrow": .overrightarrow, "overleftarrow": .overleftarrow,
    ]

    static let styles: [String: MathVariant] = [
        "mathrm": .upright, "mathup": .upright, "mathbf": .bold, "bold": .bold, "mathit": .italic, "mathbb": .double, "Bbb": .double,
        "mathcal": .script, "mathscr": .script, "mathfrak": .fraktur, "mathsf": .sans, "mathtt": .mono,
        "boldsymbol": .boldItalic, "bm": .boldItalic, "pmb": .boldItalic, "mathbfit": .boldItalic, "mathnormal": .auto,
    ]

    static let negated: [String: (text: String, say: String)] = [
        "=": ("≠", "is not equal to"), "in": ("∉", "not in"), "ni": ("∌", "does not contain"), "subset": ("⊄", "is not a subset of"),
        "subseteq": ("⊈", "is not a subset of"), "supset": ("⊅", "does not contain"), "supseteq": ("⊉", "does not contain"),
        "equiv": ("≢", "is not equivalent to"), "<": ("≮", "is not less than"), ">": ("≯", "is not greater than"),
        "leq": ("≰", "is not less than or equal to"), "le": ("≰", "is not less than or equal to"),
        "geq": ("≱", "is not greater than or equal to"), "ge": ("≱", "is not greater than or equal to"),
        "exists": ("∄", "there does not exist"), "mid": ("∤", "does not divide"), "parallel": ("∦", "is not parallel to"),
        "sim": ("≁", "is not similar to"), "approx": ("≉", "is not approximately"), "cong": ("≇", "is not congruent to"),
        "to": ("↛", "does not go to"), "rightarrow": ("↛", "does not go to"), "Rightarrow": ("⇏", "does not imply"),
    ]

    static let operators: [String: MathOperator] = {
        var out: [String: MathOperator] = [:]
        let symbols: [(String, String, Bool, String)] = [
            ("sum", "∑", true, "the sum"), ("prod", "∏", true, "the product"), ("coprod", "∐", true, "the coproduct"),
            ("int", "∫", false, "the integral"), ("smallint", "∫", false, "the integral"), ("iint", "∬", false, "the double integral"),
            ("iiint", "∭", false, "the triple integral"), ("oint", "∮", false, "the contour integral"), ("oiint", "∯", false, "the surface integral"),
            ("bigcup", "⋃", true, "the union"), ("bigcap", "⋂", true, "the intersection"), ("bigoplus", "⨁", true, "the direct sum"),
            ("bigotimes", "⨂", true, "the tensor product"), ("bigodot", "⨀", true, "the circled dot product"),
            ("biguplus", "⨄", true, "the disjoint union"), ("bigsqcup", "⨆", true, "the join"), ("bigvee", "⋁", true, "the disjunction"),
            ("bigwedge", "⋀", true, "the conjunction"),
        ]
        for (name, sign, limits, say) in symbols { out[name] = MathOperator(text: sign, symbol: true, limits: limits, say: say) }
        let names: [(String, String)] = [
            ("sin", "sine"), ("cos", "cosine"), ("tan", "tangent"), ("cot", "cotangent"), ("sec", "secant"), ("csc", "cosecant"),
            ("arcsin", "arc sine"), ("arccos", "arc cosine"), ("arctan", "arc tangent"), ("sinh", "hyperbolic sine"),
            ("cosh", "hyperbolic cosine"), ("tanh", "hyperbolic tangent"), ("coth", "hyperbolic cotangent"), ("log", "log"),
            ("ln", "natural log"), ("lg", "log"), ("exp", "exp"), ("arg", "argument"), ("deg", "degree"), ("dim", "dimension"),
            ("hom", "hom"), ("ker", "kernel"),
        ]
        for (name, say) in names { out[name] = MathOperator(text: name, symbol: false, limits: false, say: say) }
        let limited: [(String, String, String)] = [
            ("lim", "lim", "the limit"), ("limsup", "lim sup", "the limit superior"), ("liminf", "lim inf", "the limit inferior"),
            ("max", "max", "the maximum"), ("min", "min", "the minimum"), ("sup", "sup", "the supremum"), ("inf", "inf", "the infimum"),
            ("det", "det", "the determinant"), ("gcd", "gcd", "the greatest common divisor"), ("Pr", "Pr", "the probability"),
            ("argmax", "arg max", "the arg max"), ("argmin", "arg min", "the arg min"),
        ]
        for (name, text, say) in limited { out[name] = MathOperator(text: text, symbol: false, limits: true, say: say) }
        return out
    }()
}

/// Letters in Unicode's mathematical alphabets, which a maths font draws with their own shapes and spacing.
nonisolated enum MathLetters {
    private static let holes: [UInt32: UInt32] = [
        0x1D455: 0x210E, 0x1D49D: 0x212C, 0x1D4A0: 0x2130, 0x1D4A1: 0x2131, 0x1D4A3: 0x210B, 0x1D4A4: 0x2110, 0x1D4A7: 0x2112,
        0x1D4A8: 0x2133, 0x1D4AD: 0x211B, 0x1D4BA: 0x212F, 0x1D4BC: 0x210A, 0x1D4C4: 0x2134, 0x1D506: 0x212D, 0x1D50B: 0x210C,
        0x1D50C: 0x2111, 0x1D515: 0x211C, 0x1D51D: 0x2128, 0x1D53A: 0x2102, 0x1D53F: 0x210D, 0x1D545: 0x2115, 0x1D547: 0x2119,
        0x1D548: 0x211A, 0x1D549: 0x211D, 0x1D551: 0x2124,
    ]

    private static func string(_ value: UInt32) -> String {
        Unicode.Scalar(holes[value] ?? value).map { String(Character($0)) } ?? "?"
    }

    static func styled(_ c: Character, _ variant: MathVariant) -> String {
        guard let value = c.unicodeScalars.first?.value else { return String(c) }
        let capital = value >= 65 && value <= 90, small = value >= 97 && value <= 122, digit = value >= 48 && value <= 57
        if digit {
            let base: UInt32? = switch variant {
            case .bold, .boldItalic: 0x1D7CE
            case .double: 0x1D7D8
            case .sans: 0x1D7E2
            case .mono: 0x1D7F6
            default: nil
            }
            return base.map { string($0 + value - 48) } ?? String(c)
        }
        guard capital || small else { return String(c) }
        let base: UInt32? = switch variant {
        case .auto, .italic: 0x1D434
        case .upright: nil
        case .bold: 0x1D400
        case .boldItalic: 0x1D468
        case .double: 0x1D538
        case .script: 0x1D49C
        case .fraktur: 0x1D504
        case .sans: 0x1D5A0
        case .mono: 0x1D670
        }
        return base.map { string($0 + (capital ? value - 65 : value - 97 + 26)) } ?? String(c)
    }

    /// A Greek letter in its style: small letters slant, capitals stand, as TeX sets them. Nil when it is not one.
    static func greek(_ value: UInt32, _ variant: MathVariant) -> String? {
        let extras: [UInt32: UInt32] = [0x3F5: 26, 0x3D1: 27, 0x3F0: 28, 0x3D5: 29, 0x3F1: 30, 0x3D6: 31]
        let small = value >= 0x3B1 && value <= 0x3C9, capital = value >= 0x391 && value <= 0x3A9
        guard small || capital || extras[value] != nil else { return nil }
        let base: UInt32? = switch variant {
        case .upright: nil
        case .bold: 0x1D6A8
        case .boldItalic: 0x1D71C
        case .italic: 0x1D6E2
        default: capital ? nil : 0x1D6E2
        }
        guard let base else { return string(value) }
        if capital { return string(base + value - 0x391) }
        return string(base + 26 + (extras[value] ?? (value - 0x3B1)))
    }
}
