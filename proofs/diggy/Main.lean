import Diggy

namespace Diggy.Vectors

private def jsonBool (value : Bool) : String := if value then "true" else "false"
private def jsonCoord (point : Coord) : String := s!"[{point.1},{point.2}]"
private def jsonCoords (points : List Coord) : String :=
  "[" ++ String.intercalate "," (points.map jsonCoord) ++ "]"
private def jsonIntList (values : List Int) : String :=
  "[" ++ String.intercalate "," (values.map toString) ++ "]"
private def jsonSupports (supports : List Support) : String :=
  "[" ++ String.intercalate ","
    (supports.map (fun s => s!"[{s.strengthCenti},{s.supportMicro}]")) ++ "]"

private def emitKernel : IO Unit := do
  for radius in Radius.all do
    let summary :=
      "{\"kind\":\"kernel_summary\",\"R\":" ++ toString radius.toNat ++
      ",\"nonzero_points\":" ++ toString (nonzeroWeightOffsets radius).length ++
      ",\"weight_sum\":" ++ toString (weightSum radius) ++
      ",\"sum_cell_weight\":" ++ toString (sumCellWeight radius) ++
      ",\"sum_kernel_micro\":" ++ toString (sumKernelMicro radius) ++
      ",\"quantization_error\":" ++ toString (kernelQuantizationError radius) ++ "}"
    IO.println summary
    for point in kernelOffsets radius do
      let micro := kernelMicro radius point.1 point.2
      if micro != 0 then
        IO.println <|
          "{\"kind\":\"kernel\",\"R\":" ++ toString radius.toNat ++
          ",\"ox\":" ++ toString point.1 ++ ",\"oy\":" ++ toString point.2 ++
          ",\"cell_weight\":" ++ toString (cellWeight radius point.1 point.2) ++
          ",\"weight_sum\":" ++ toString (weightSum radius) ++
          ",\"kernel_micro\":" ++ toString micro ++ "}"

private def emitQuality : IO Unit := do
  for quality in Quality.all do
    IO.println <|
      "{\"kind\":\"quality\",\"level\":" ++ toString quality.level ++
      ",\"R\":" ++ toString quality.radius ++ "}"

private def emitStress (id : String) (openMicro : Int) (supports : List Support)
    (floorCenti : Int) : IO Unit := do
  let value := clampedStress openMicro supports floorCenti
  let expiry := resolveCountdown value
  IO.println <|
    "{\"kind\":\"stress\",\"id\":\"" ++ id ++ "\",\"open_micro\":" ++
    toString openMicro ++ ",\"supports\":" ++ jsonSupports supports ++
    ",\"floor_centi\":" ++ toString floorCenti ++ ",\"stress\":" ++ toString value ++
    ",\"warning\":" ++ jsonBool (decide (warns value)) ++
    ",\"collapse\":" ++ jsonBool (decide (collapses value)) ++
    ",\"expiry\":\"" ++ (if expiry == .collapse then "collapse" else "cancel") ++ "\"}"

private def emitStressVectors : IO Unit := do
  emitStress "warning_minus_1" 825000 [⟨1, 1⟩] 0
  emitStress "warning_exact" 825000 [] 0
  emitStress "warning_plus_1" 825001 [⟨1, 399⟩] 0
  emitStress "collapse_minus_1" 892500 [⟨1, 1⟩] 0
  emitStress "collapse_exact" 892500 [] 0
  emitStress "collapse_plus_1" 892501 [⟨1, 399⟩] 0
  emitStress "four_point_zero" 1000000 [] 0
  emitStress "wall_and_floor" 900000 [fullSupport 80] 60
  emitStress "two_supports" 900000 [fullSupport 80, fullSupport 20] 60

private def emitFrontier (id : String) (opened newly : List Coord) : IO Unit :=
  IO.println <|
    "{\"kind\":\"frontier\",\"id\":\"" ++ id ++ "\",\"opened\":" ++
    jsonCoords opened ++ ",\"newly_opened\":" ++ jsonCoords newly ++
    ",\"covered\":" ++ jsonCoords (canonicalFrontier opened newly) ++ "}"

private def emitFirstOpen (id : String) (initial : FrontierState) (point : Coord) : IO Unit :=
  let first := firstOpen initial point
  let second := firstOpen first.state point
  IO.println <|
    "{\"kind\":\"first_open\",\"id\":\"" ++ id ++ "\",\"initial_opened\":" ++
    jsonCoords initial.opened ++ ",\"initial_awarded\":" ++ jsonCoords initial.awarded ++
    ",\"point\":" ++ jsonCoord point ++
    ",\"first_awarded\":" ++ jsonBool first.awarded ++
    ",\"second_awarded\":" ++ jsonBool second.awarded ++
    ",\"opened_after\":" ++ jsonCoords second.state.opened ++
    ",\"awarded_after\":" ++ jsonCoords second.state.awarded ++ "}"

private def emitFrontierVectors : IO Unit := do
  emitFrontier "origin" [] [(0, 0)]
  emitFrontier "exclude_open" [(1, 0)] [(0, 0)]
  emitFrontier "order_ab" [] [(0, 0), (10, 0)]
  emitFrontier "order_ba" [] [(10, 0), (0, 0)]
  emitFirstOpen "new" { opened := [], awarded := [] } (0, 0)
  emitFirstOpen "existing" ⟨[(0, 0)], [(0, 0)]⟩ (0, 0)

private def completeOutputs : ScienceOutputs :=
  { automation := 2000, logistic := 2000, chemical := 2000, metallurgic := 2000,
    electromagnetic := 2000, agricultural := 2000, cryogenic := 2000 }

private def outputsJson (o : ScienceOutputs) : String :=
  "{\"automation\":" ++ toString o.automation ++ ",\"logistic\":" ++
  toString o.logistic ++ ",\"chemical\":" ++ toString o.chemical ++
  ",\"metallurgic\":" ++ toString o.metallurgic ++ ",\"electromagnetic\":" ++
  toString o.electromagnetic ++ ",\"agricultural\":" ++ toString o.agricultural ++
  ",\"cryogenic\":" ++ toString o.cryogenic ++ "}"

private def emitVictory (id : String) (outputs : ScienceOutputs) (muted : Bool) : IO Unit :=
  let initial : VictoryState := { completed := false, achieveCount := 0 }
  let once := checkVictory outputs muted initial
  let twice := checkVictory outputs muted once
  IO.println <|
    "{\"kind\":\"victory\",\"id\":\"" ++ id ++ "\",\"outputs\":" ++ outputsJson outputs ++
    ",\"muted\":" ++ jsonBool muted ++
    ",\"ready\":" ++ jsonBool (decide (VictoryReady outputs muted)) ++
    ",\"completed_after_once\":" ++ jsonBool once.completed ++
    ",\"achieve_count_once\":" ++ toString once.achieveCount ++
    ",\"achieve_count_twice\":" ++ toString twice.achieveCount ++ "}"

private def emitVictoryVectors : IO Unit := do
  emitVictory "all_ready" completeOutputs false
  emitVictory "missing_automation" { completeOutputs with automation := 1999 } false
  emitVictory "missing_logistic" { completeOutputs with logistic := 1999 } false
  emitVictory "missing_chemical" { completeOutputs with chemical := 1999 } false
  emitVictory "missing_metallurgic" { completeOutputs with metallurgic := 1999 } false
  emitVictory "missing_electromagnetic" { completeOutputs with electromagnetic := 1999 } false
  emitVictory "missing_agricultural" { completeOutputs with agricultural := 1999 } false
  emitVictory "missing_cryogenic" { completeOutputs with cryogenic := 1999 } false
  emitVictory "all_ready_but_muted" completeOutputs true

def main : IO Unit := do
  emitKernel
  emitQuality
  emitStressVectors
  emitFrontierVectors
  emitVictoryVectors

end Diggy.Vectors

def main : IO Unit := Diggy.Vectors.main
