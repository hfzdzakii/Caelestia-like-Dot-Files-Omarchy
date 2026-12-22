.pragma library

// Safe recursive-descent math expression evaluator (strict allowlist, no eval).
// Allowed: numbers (with decimals & scientific notation), + - * / % ^ ( ),
// constants (pi, e), and functions (sqrt, abs, sin, cos, tan, log, round, floor, ceil).

var CONSTANTS = {
  "pi": Math.PI,
  "e": Math.E
}

var FUNCTIONS = {
  "sqrt": Math.sqrt,
  "abs": Math.abs,
  "sin": Math.sin,
  "cos": Math.cos,
  "tan": Math.tan,
  "log": Math.log,
  "round": Math.round,
  "floor": Math.floor,
  "ceil": Math.ceil
}

function tokenize(expr) {
  var tokens = []
  var i = 0
  var n = expr.length

  while (i < n) {
    var ch = expr.charAt(i)

    if (ch === " " || ch === "\t" || ch === "\n" || ch === "\r") {
      i++
      continue
    }

    // Number literal: digits, optional decimal, optional scientific exponent (e.g. 1e5, 2.5e-3)
    if ((ch >= "0" && ch <= "9") || ch === ".") {
      var start = i
      var hasDot = false
      var hasDigit = false
      while (i < n) {
        var c = expr.charAt(i)
        if (c >= "0" && c <= "9") {
          hasDigit = true
          i++
        } else if (c === "." && !hasDot) {
          hasDot = true
          i++
        } else if (c === "_" && hasDigit) {
          i++
        } else {
          break
        }
      }
      if (!hasDigit) return { error: "invalid_number" }

      // Optional exponent only if followed by digit or (+/-)digit
      if (i < n && (expr.charAt(i) === "e" || expr.charAt(i) === "E")) {
        var expPos = i + 1
        if (expPos < n && (expr.charAt(expPos) === "+" || expr.charAt(expPos) === "-")) {
          expPos++
        }
        if (expPos < n && expr.charAt(expPos) >= "0" && expr.charAt(expPos) <= "9") {
          i = expPos
          while (i < n && expr.charAt(i) >= "0" && expr.charAt(i) <= "9") {
            i++
          }
        }
      }

      var rawNum = expr.slice(start, i).replace(/_/g, "")
      var num = Number(rawNum)
      if (!isFinite(num)) return { error: "invalid_number" }
      tokens.push({ type: "num", value: num })
      continue
    }

    // Identifier: strictly lowercase/uppercase ASCII letters
    if ((ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z")) {
      var idStart = i
      while (i < n) {
        var ic = expr.charAt(i)
        if ((ic >= "a" && ic <= "z") || (ic >= "A" && ic <= "Z")) {
          i++
        } else {
          break
        }
      }
      var ident = expr.slice(idStart, i).toLowerCase()
      if (Object.prototype.hasOwnProperty.call(FUNCTIONS, ident)) {
        tokens.push({ type: "func", value: ident })
      } else if (Object.prototype.hasOwnProperty.call(CONSTANTS, ident)) {
        tokens.push({ type: "const", value: ident })
      } else {
        return { error: "unknown_identifier" }
      }
      continue
    }

    // Operators & parentheses
    if (ch === "+" || ch === "-" || ch === "*" || ch === "/" || ch === "%" || ch === "^") {
      tokens.push({ type: "op", value: ch })
      i++
      continue
    }

    if (ch === "(") {
      tokens.push({ type: "lparen", value: "(" })
      i++
      continue
    }

    if (ch === ")") {
      tokens.push({ type: "rparen", value: ")" })
      i++
      continue
    }

    return { error: "unexpected_char" }
  }

  return { tokens: tokens }
}

function formatRaw(value) {
  if (!isFinite(value)) return ""
  // Eliminate IEEE-754 dust like 0.30000000000000004 while preserving precision
  var cleaned = Number(value.toPrecision(12))
  if (Object.is(cleaned, -0)) cleaned = 0
  return String(cleaned)
}

function evaluate(input) {
  var expr = String(input || "").trim()
  if (expr.length === 0) {
    return { ok: false, empty: true, value: 0, raw: "" }
  }
  if (expr.length > 200) {
    return { ok: false, empty: false, error: "too_long", value: 0, raw: "" }
  }

  var lexed = tokenize(expr)
  if (lexed.error) {
    return { ok: false, empty: false, error: lexed.error, value: 0, raw: "" }
  }

  var tokens = lexed.tokens
  if (tokens.length === 0) {
    return { ok: false, empty: true, value: 0, raw: "" }
  }

  var pos = 0
  var depth = 0
  var MAX_DEPTH = 64

  function peek() {
    return pos < tokens.length ? tokens[pos] : null
  }

  function consume() {
    return tokens[pos++]
  }

  function parseExpression() {
    var left = parseTerm()
    if (left === null) return null
    while (true) {
      var tok = peek()
      if (tok && tok.type === "op" && (tok.value === "+" || tok.value === "-")) {
        consume()
        var right = parseTerm()
        if (right === null) return null
        left = tok.value === "+" ? (left + right) : (left - right)
      } else {
        break
      }
    }
    return left
  }

  function parseTerm() {
    var left = parseUnary()
    if (left === null) return null
    while (true) {
      var tok = peek()
      if (tok && tok.type === "op" && (tok.value === "*" || tok.value === "/" || tok.value === "%")) {
        consume()
        var right = parseUnary()
        if (right === null) return null
        if (tok.value === "*") {
          left = left * right
        } else if (tok.value === "/") {
          if (right === 0) return null
          left = left / right
        } else {
          if (right === 0) return null
          left = left % right
        }
      } else if (tok && (tok.type === "lparen" || tok.type === "const" || tok.type === "func")) {
        // Implicit multiplication: e.g. 2(3+4), 2pi, 3sqrt(9)
        var implicitRight = parseUnary()
        if (implicitRight === null) return null
        left = left * implicitRight
      } else {
        break
      }
    }
    return left
  }

  function parseUnary() {
    var tok = peek()
    if (tok && tok.type === "op" && (tok.value === "+" || tok.value === "-")) {
      consume()
      var operand = parseUnary()
      if (operand === null) return null
      return tok.value === "-" ? -operand : operand
    }
    return parsePower()
  }

  function parsePower() {
    var base = parsePrimary()
    if (base === null) return null
    var tok = peek()
    if (tok && tok.type === "op" && tok.value === "^") {
      consume()
      var exponent = parseUnary()
      if (exponent === null) return null
      return Math.pow(base, exponent)
    }
    return base
  }

  function parsePrimary() {
    depth++
    if (depth > MAX_DEPTH) return null

    var tok = peek()
    var result = null

    if (!tok) {
      depth--
      return null
    }

    if (tok.type === "num") {
      consume()
      result = tok.value
    } else if (tok.type === "const") {
      consume()
      result = CONSTANTS[tok.value]
    } else if (tok.type === "func") {
      consume()
      var fn = FUNCTIONS[tok.value]
      var next = peek()
      if (!next || next.type !== "lparen") {
        depth--
        return null
      }
      consume() // '('
      var arg = parseExpression()
      if (arg === null) {
        depth--
        return null
      }
      var closeParen = peek()
      if (!closeParen || closeParen.type !== "rparen") {
        depth--
        return null
      }
      consume() // ')'
      result = fn(arg)
    } else if (tok.type === "lparen") {
      consume()
      result = parseExpression()
      if (result === null) {
        depth--
        return null
      }
      var rp = peek()
      if (!rp || rp.type !== "rparen") {
        depth--
        return null
      }
      consume()
    } else {
      depth--
      return null
    }

    depth--
    return result
  }

  var val = parseExpression()
  if (val === null || pos !== tokens.length || typeof val !== "number" || !isFinite(val)) {
    return { ok: false, empty: false, error: "eval_error", value: 0, raw: "" }
  }

  var cleaned = Number(val.toPrecision(12))
  if (Object.is(cleaned, -0)) cleaned = 0

  return {
    ok: true,
    empty: false,
    value: cleaned,
    raw: formatRaw(cleaned)
  }
}
