(* test_malformed.sml -- malformed WKT returns NONE, and number formatting
   determinism (integral coords print without a trailing ".0"). *)

structure MalformedTests =
struct
  open Support
  structure G = GeoJson

  fun run () =
    let
      val () = Harness.section "malformed: returns NONE"
      val () = checkNone "empty string" ""
      val () = checkNone "garbage" "not wkt at all"
      val () = checkNone "unknown type" "CIRCLE (0 0, 5)"
      val () = checkNone "missing closing paren" "POINT (30 10"
      val () = checkNone "missing opening paren" "POINT 30 10)"
      val () = checkNone "missing coordinate" "POINT (30)"
      val () = checkNone "trailing junk" "POINT (30 10) extra"
      val () = checkNone "empty parens" "POINT ()"
      val () = checkNone "non-numeric coord" "POINT (30 abc)"
      val () = checkNone "linestring missing comma" "LINESTRING (30 10 10 30)"
      val () = checkNone "polygon single paren" "POLYGON (30 10, 40 40, 30 10)"
      val () = checkNone "collection of raw coords" "GEOMETRYCOLLECTION (30 10)"

      val () = Harness.section "number formatting: determinism"
      (* Integral coordinates drop the ".0"; fractional coordinates keep the
         minimal decimal representation. Output uses ASCII '-' for negatives. *)
      val () = checkSerialize "integral drops .0"
                 (G.Point [30.0, 10.0], "POINT (30 10)")
      val () = checkSerialize "fractional kept"
                 (G.Point [30.5, 10.25], "POINT (30.5 10.25)")
      val () = checkSerialize "negative uses ASCII minus"
                 (G.Point [~30.0, ~10.5], "POINT (-30 -10.5)")
      val () = checkSerialize "zero"
                 (G.Point [0.0, ~0.0], "POINT (0 0)")

      val () = Harness.section "malformed: ordinates must be separated"
      val () = checkNone "second decimal point" "POINT (1.2.3)"
      val () = checkNone "minus inside a number" "POINT (1-2)"
      val () = checkNone "plus inside a number" "POINT (1+2)"
      val () = checkNone "third ordinate not separated" "POINT (1 2-3)"
      val () = checkNone "exponent then a point" "POINT (1e2.5)"
      val () = checkNone "in a list" "LINESTRING (0 0, 1.5.5)"
      val () = checkParse "separators that are allowed"
                 ("LINESTRING (1\t-2,.5\n5.,1 2 -3)", "LINESTRING (1 -2, 0.5 5, 1 2 -3)")

      val () = Harness.section "malformed: ordinates too large for a real"
      val () = checkNone "1e999" "POINT (1e999 0)"
      val () = checkNone "-1e999" "POINT (0 -1e999)"
      val () = checkNone "1e999 as z" "POINT (0 0 1e999)"
      val () = checkParse "1e22 is fine"
                 ("POINT (1e22 0)", "POINT (10000000000000000000000 0)")

      val () = Harness.section "number formatting: recovers the value"
      (* the exact text, and the same real when read back *)
      fun checkCoord name (x, expected) =
        ( Harness.checkString name (expected, Wkt.fmtCoord x)
        ; Harness.check (name ^ " (reread)")
            (case Wkt.parse ("POINT (" ^ expected ^ " 0)") of
                 SOME (G.Point [y, _]) => Real.== (x, y)
               | _ => false) )
      val () = checkCoord "15 decimals" (0.123456789012345, "0.123456789012345")
      val () = checkCoord "16 decimals" (3.3000000000000003, "3.3000000000000003")
      val () = checkCoord "17 decimals" (0.30000000000000004, "0.30000000000000004")
      val () = checkCoord "0.1 + 0.2" (0.1 + 0.2, "0.30000000000000004")
      val () = checkCoord "negative" (~0.30000000000000004, "-0.30000000000000004")
      val () = checkCoord "below 1E~15" (1E~17, "0.00000000000000001")
      val () = checkCoord "several digits below 1E~15" (1.25E~18, "0.00000000000000000125")
      val () = checkCoord "digits both sides" (1234.5678900000003, "1234.5678900000003")
    in
      ()
    end
end
