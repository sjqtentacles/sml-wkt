(* wkt.sml

   Well-Known Text (WKT) parser and serializer, built on the geometry AST of
   the vendored sml-geo (`GeoJson.geometry`). Pure SML: no FFI, no IO, no
   clock, no randomness, no threads. Output is byte-identical across MLton and
   Poly/ML thanks to the hand-written coordinate formatter (`fmtCoord`). *)

structure Wkt :> WKT =
struct
  type geometry = GeoJson.geometry

  open GeoJson

  (* ======================================================================
   * Deterministic coordinate formatting
   *
   * `Real.toString` is not byte-identical across compilers, so format every
   * coordinate ourselves. Integral values print without a fraction; otherwise
   * print the shortest fixed-decimal string that recovers the value, with
   * trailing zeros trimmed. Negatives use ASCII '-'.
   * ====================================================================== *)

  (* Trim trailing zeros (and a dangling '.') from a fixed-decimal string with
     no sign and no exponent, e.g. "30.500" -> "30.5", "30.000" -> "30". *)
  fun trimZeros s =
    if CharVector.exists (fn c => c = #".") s
    then
      let
        fun dropZeros i =
          if i >= 0 andalso String.sub (s, i) = #"0"
          then dropZeros (i - 1)
          else i
        val last = dropZeros (size s - 1)
        val last = if last >= 0 andalso String.sub (s, last) = #"."
                   then last - 1
                   else last
      in
        String.substring (s, 0, last + 1)
      end
    else s

  (* Real.fromString, but right on Poly/ML 5.9.2 for arm64 too: that returns
     half the value of many decimals that round to a power of two, such as
     2.220446049250313E~16 or 9223372036854775808.0. Text cut to 3 significant
     digits is not misread and is at most 1% low, which is enough to tell. Where
     Real.fromString is right this changes nothing. *)
  fun realFromString s =
    case Real.fromString s of
      NONE => NONE
    | SOME r =>
        if not (Real.== (Real.abs (#man (Real.toManExp r)), 0.5)) then SOME r
        else
          let
            fun cut (_, []) = []
              | cut (n, c :: cs) =
                  if c = #"e" orelse c = #"E" then c :: cs
                  else if not (Char.isDigit c) orelse (n = 0 andalso c = #"0")
                  then c :: cut (n, cs)
                  else (if n < 3 then c else #"0") :: cut (n + 1, cs)
          in
            case Real.fromString (String.implode (cut (0, String.explode s))) of
              SOME low => if Real.abs low > 1.5 * Real.abs r then SOME (2.0 * r) else SOME r
            | NONE => SOME r
          end

  fun recovers (a, s) =
    case realFromString s of
        SOME r => Real.== (r, a)
      | NONE => false

  (* The fewest significant digits that recover `a` > 0 (17 always do), written
     without an exponent. *)
  fun fmtDigits a =
    let
      fun search n =
        let val s = Real.fmt (StringCvt.SCI (SOME (n - 1))) a
        in if n >= 17 orelse recovers (a, s) then s else search (n + 1) end
      (* "d.dddE~ee" *)
      val (mant, exp) = Substring.splitl (fn c => c <> #"E") (Substring.full (search 1))
      val digits = String.translate (fn c => if c = #"." then "" else String.str c)
                                    (Substring.string mant)
      val point = 1 + Option.valOf (Int.fromString (Substring.string (Substring.triml 1 exp)))
      val n = size digits
      fun zeros k = CharVector.tabulate (k, fn _ => #"0")
    in
      if point <= 0 then "0." ^ zeros (~ point) ^ digits
      else if point >= n then digits ^ zeros (point - n)
      else String.substring (digits, 0, point) ^ "." ^ String.extract (digits, point, NONE)
    end

  fun fmtCoord (x : real) : string =
    if Real.isNan x then "NaN"
    else if not (Real.isFinite x) then (if x < 0.0 then "-Inf" else "Inf")
    else
      let
        (* Normalize negative zero to a positive sign. *)
        val neg = x < 0.0 andalso Real.!= (x, 0.0)
        val a = Real.abs x
        (* Find the fewest decimals that round-trips a back to itself; a value
           that needs more than 15 is laid out from its significant digits. *)
        fun search k =
          if k > 15 then fmtDigits a
          else
            let val s = Real.fmt (StringCvt.FIX (SOME k)) a
            in if recovers (a, s) then s else search (k + 1) end
        val body = trimZeros (search 0)
        (* Guard against a "-0" result after trimming. *)
        val body = if body = "" then "0" else body
      in
        if neg andalso body <> "0" then "-" ^ body else body
      end

  (* ======================================================================
   * Serializer
   * ====================================================================== *)

  fun fmtPos (p : pos) = String.concatWith " " (List.map fmtCoord p)

  (* "p1, p2, ..." *)
  fun fmtPosList ps = String.concatWith ", " (List.map fmtPos ps)

  (* A list member: "(...)", or "EMPTY" if it has no parts of its own. *)
  fun fmtMember _ [] = "EMPTY"
    | fmtMember fmt xs = "(" ^ fmt xs ^ ")"

  (* "(p1, p2, ...)" -- a parenthesized coordinate sequence (a ring/line). *)
  fun fmtRing ps = fmtMember fmtPosList ps

  (* "(r1), (r2), ..." -- a list of rings. *)
  fun fmtRings rings = String.concatWith ", " (List.map fmtRing rings)

  fun serialize g =
    case g of
        Point [] => "POINT EMPTY"
      | Point p => "POINT (" ^ fmtPos p ^ ")"
      | LineString [] => "LINESTRING EMPTY"
      | LineString ps => "LINESTRING (" ^ fmtPosList ps ^ ")"
      | Polygon [] => "POLYGON EMPTY"
      | Polygon rings => "POLYGON (" ^ fmtRings rings ^ ")"
      | MultiPoint [] => "MULTIPOINT EMPTY"
      | MultiPoint ps =>
          "MULTIPOINT (" ^ String.concatWith ", " (List.map (fmtMember fmtPos) ps) ^ ")"
      | MultiLineString [] => "MULTILINESTRING EMPTY"
      | MultiLineString lines => "MULTILINESTRING (" ^ fmtRings lines ^ ")"
      | MultiPolygon [] => "MULTIPOLYGON EMPTY"
      | MultiPolygon polys =>
          "MULTIPOLYGON (" ^ String.concatWith ", " (List.map (fmtMember fmtRings) polys) ^ ")"
      | GeometryCollection [] => "GEOMETRYCOLLECTION EMPTY"
      | GeometryCollection gs =>
          "GEOMETRYCOLLECTION (" ^ String.concatWith ", " (List.map serialize gs) ^ ")"

  (* ======================================================================
   * Parser
   *
   * A small hand-rolled recursive-descent parser over a character list with an
   * explicit position. Every primitive returns `(value, rest)` or raises
   * `Bad`; `parse` catches `Bad` and returns NONE.
   * ====================================================================== *)

  exception Bad

  fun isWs c = c = #" " orelse c = #"\t" orelse c = #"\n" orelse c = #"\r"

  fun skipWs cs =
    case cs of
        c :: rest => if isWs c then skipWs rest else cs
      | [] => cs

  (* Consume the literal character `c` (after leading whitespace). *)
  fun expect c cs =
    case skipWs cs of
        d :: rest => if d = c then rest else raise Bad
      | [] => raise Bad

  (* Peek the next non-whitespace character, if any. *)
  fun peek cs =
    case skipWs cs of
        c :: _ => SOME c
      | [] => NONE

  fun isDigit c = c >= #"0" andalso c <= #"9"

  (* Parse a number: optional sign, digits, optional fraction, optional
     exponent. Accepts forms like 30, -30, 30.5, .5, 3e2, -3.0E-1. The number
     must end at whitespace, a comma, a close paren or the end of the input, so
     "1.2.3" and "1-2" are not read as two numbers. A value too large for a
     real is rejected. *)
  fun parseNumber cs =
    let
      val cs = skipWs cs
      fun takeWhile p cs acc =
        case cs of
            c :: rest => if p c then takeWhile p rest (c :: acc) else (rev acc, cs)
          | [] => (rev acc, cs)

      (* sign *)
      val (sign, cs) =
        case cs of
            #"-" :: rest => ([#"-"], rest)
          | #"+" :: rest => ([], rest)
          | _ => ([], cs)
      val (intPart, cs) = takeWhile isDigit cs []
      val (fracPart, cs) =
        case cs of
            #"." :: rest =>
              let val (fs, cs') = takeWhile isDigit rest []
              in (#"." :: fs, cs') end
          | _ => ([], cs)
      (* must have at least one digit overall *)
      val () = if null intPart andalso (case fracPart of [] => true | [#"."] => true | _ => false)
               then raise Bad else ()
      val (expPart, cs) =
        case cs of
            e :: rest =>
              if e = #"e" orelse e = #"E"
              then
                let
                  val (esign, rest2) =
                    case rest of
                        #"-" :: r => ([#"-"], r)
                      | #"+" :: r => ([#"+"], r)
                      | _ => ([], rest)
                  val (eds, rest3) = takeWhile isDigit rest2 []
                  val () = if null eds then raise Bad else ()
                in (e :: (esign @ eds), rest3) end
              else ([], cs)
          | [] => ([], cs)
      val str = String.implode (sign @ intPart @ fracPart @ expPart)
      val () =
        case cs of
            c :: _ => if isWs c orelse c = #"," orelse c = #")" then () else raise Bad
          | [] => ()
    in
      case realFromString str of
          SOME r => if Real.isFinite r then (r, cs) else raise Bad
        | NONE => raise Bad
    end

  (* Parse a position: two numbers, optionally a third (z), separated by
     whitespace, stopping at a comma or close paren. A fourth bare number is a
     malformed coordinate sequence. *)
  fun parsePos cs =
    let
      val (x, cs) = parseNumber cs
      val (y, cs) = parseNumber cs
      (* optional third coordinate, only if the next token is a number *)
      val (coords, cs) =
        case peek cs of
            SOME c =>
              if c = #"," orelse c = #")" then ([x, y], cs)
              else let val (z, cs') = parseNumber cs in ([x, y, z], cs') end
          | NONE => ([x, y], cs)
      (* after an optional z, the next token must be a separator/terminator *)
      val () =
        case peek cs of
            SOME c => if c = #"," orelse c = #")" then () else raise Bad
          | NONE => ()
    in
      (coords, cs)
    end

  (* Parse a comma-separated, parenthesized list using `item`:
       ( item , item , ... )
     `item` consumes one element and returns (value, rest). *)
  fun parseParenList item cs =
    let
      val cs = expect #"(" cs
      fun loop acc cs =
        let
          val (v, cs) = item cs
        in
          case peek cs of
              SOME #"," => loop (v :: acc) (expect #"," cs)
            | SOME #")" => (rev (v :: acc), expect #")" cs)
            | _ => raise Bad
        end
    in
      loop [] cs
    end

  (* Try to consume the keyword EMPTY (case-insensitive) after whitespace.
     Returns SOME rest if matched. *)
  fun tryEmpty cs =
    let
      val cs0 = skipWs cs
      fun matchKw kw cs =
        let
          fun go [] cs = SOME cs
            | go (k :: ks) (c :: rest) =
                if Char.toUpper c = k then go ks rest else NONE
            | go _ [] = NONE
        in go (String.explode kw) cs end
    in
      matchKw "EMPTY" cs0
    end

  (* A list member: EMPTY (read as []), or what `item` parses. *)
  fun orEmpty item cs =
    case tryEmpty cs of
        SOME cs' => ([], cs')
      | NONE => item cs

  (* A comma-separated list of positions (a line / ring body), parenthesized. *)
  fun parseCoordSeq cs = parseParenList parsePos cs

  (* A parenthesized list of lines / rings, any of which may be EMPTY. *)
  fun parseCoordSeqs cs = parseParenList (orEmpty parseCoordSeq) cs

  (* Read the leading geometry keyword (letters), upper-cased. *)
  fun parseKeyword cs =
    let
      val cs = skipWs cs
      fun isAlpha c = (c >= #"A" andalso c <= #"Z") orelse (c >= #"a" andalso c <= #"z")
      fun go acc cs =
        case cs of
            c :: rest => if isAlpha c then go (Char.toUpper c :: acc) rest else (String.implode (rev acc), cs)
          | [] => (String.implode (rev acc), cs)
      val (kw, cs) = go [] cs
      val () = if kw = "" then raise Bad else ()
    in
      (kw, cs)
    end

  (* A single parenthesized position: "(x y)". *)
  fun parseParenPos cs =
    let
      val cs = expect #"(" cs
      val (p, cs) = parsePos cs
      val cs = expect #")" cs
    in
      (p, cs)
    end

  (* Parse a MULTIPOINT body, accepting both notations:
       ((x y), (x y))   and   (x y, x y)
     Both normalize to a `pos list`. A point may also be EMPTY. *)
  fun parseMultiPoint cs =
    let
      (* an item is either "(x y)" or "x y" *)
      fun item cs =
        case peek cs of
            SOME #"(" => parseParenPos cs
          | _ => parsePos cs
    in
      parseParenList (orEmpty item) cs
    end

  (* The empty geometry for a given keyword. *)
  fun emptyFor kw =
    case kw of
        "POINT" => Point []
      | "LINESTRING" => LineString []
      | "POLYGON" => Polygon []
      | "MULTIPOINT" => MultiPoint []
      | "MULTILINESTRING" => MultiLineString []
      | "MULTIPOLYGON" => MultiPolygon []
      | "GEOMETRYCOLLECTION" => GeometryCollection []
      | _ => raise Bad

  (* Parse a geometry (recursively, for GEOMETRYCOLLECTION). Returns
     (geometry, rest). Handles the EMPTY form for every type. *)
  fun parseGeometry cs =
    let
      val (kw, cs) = parseKeyword cs
    in
      case tryEmpty cs of
          SOME cs' => (emptyFor kw, cs')
        | NONE =>
            (case kw of
                 "POINT" =>
                   let val (p, cs) = parseParenPos cs in (Point p, cs) end
               | "LINESTRING" =>
                   let val (ps, cs) = parseCoordSeq cs in (LineString ps, cs) end
               | "POLYGON" =>
                   let val (rings, cs) = parseCoordSeqs cs
                   in (Polygon rings, cs) end
               | "MULTIPOINT" =>
                   let val (ps, cs) = parseMultiPoint cs in (MultiPoint ps, cs) end
               | "MULTILINESTRING" =>
                   let val (lines, cs) = parseCoordSeqs cs
                   in (MultiLineString lines, cs) end
               | "MULTIPOLYGON" =>
                   let val (polys, cs) = parseParenList (orEmpty parseCoordSeqs) cs
                   in (MultiPolygon polys, cs) end
               | "GEOMETRYCOLLECTION" =>
                   let val (gs, cs) = parseParenList parseGeometry cs
                   in (GeometryCollection gs, cs) end
               | _ => raise Bad)
    end

  (* Top-level entry. *)
  fun parse s =
    let
      val cs = String.explode s
      val (g, cs) = parseGeometry cs
    in
      case skipWs cs of
          [] => SOME g
        | _ => NONE
    end
    handle Bad => NONE | _ => NONE
end
