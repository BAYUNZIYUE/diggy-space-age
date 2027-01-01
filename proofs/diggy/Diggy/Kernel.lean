/-
  Diggy openness-degree kernels and support quality rules, using only Lean's
  core library.

  The rational inequalities in the design are multiplied by their positive
  denominators.  Thus no floating point or rational-number approximation is
  involved in deciding ring membership.  `kernelMicro` is exactly
  floor(1,000,000 * cellWeight / (4 * weightSum) + 1/2).  The old weighted
  kernel support model has been removed; support coverage is the hard-circle
  model in `Stress.lean`, while this module keeps the open-degree kernel and
  the exact support-quality tables/constants.
-/
namespace Diggy

inductive Radius where
  | R4 | R5 | R6 | R7 | R8 | R10
  deriving DecidableEq, Repr

namespace Radius

def toNat : Radius → Nat
  | .R4 => 4
  | .R5 => 5
  | .R6 => 6
  | .R7 => 7
  | .R8 => 8
  | .R10 => 10

def all : List Radius := [.R4, .R5, .R6, .R7, .R8, .R10]

instance : Inhabited Radius := ⟨.R4⟩

end Radius

/-- `25 * r²`, where `r = R + 0.2`. -/
def scaledRadiusSquared (radius : Radius) : Int :=
  let n : Int := 5 * (Radius.toNat radius : Int) + 1
  n * n

def distanceSquared (x y : Int) : Int := x * x + y * y

/-- Ring weights 4/3/2/0, with all three rational comparisons cleared. -/
def weight (radius : Radius) (x y : Int) : Nat :=
  let d := distanceSquared x y
  let r := scaledRadiusSquared radius
  if 225 * d ≤ r then 4
  else if 225 * d ≤ 4 * r then 3
  else if 25 * d ≤ r then 2
  else 0

/-- The radius-R square of support-point offsets, in deterministic order. -/
def supportAxis (radius : Radius) : List Int :=
  (List.range (2 * Radius.toNat radius + 1)).map
    (fun n : Nat => (n : Int) - (Radius.toNat radius : Int))

def supportOffsets (radius : Radius) : List (Int × Int) :=
  (supportAxis radius).flatMap
    (fun x => (supportAxis radius).map (fun y => (x, y)))

def weightSum (radius : Radius) : Nat :=
  (supportOffsets radius).foldl
    (fun total point => total + weight radius point.1 point.2) 0

def nonzeroWeightOffsets (radius : Radius) : List (Int × Int) :=
  (supportOffsets radius).filter
    (fun point => weight radius point.1 point.2 != 0)

/-- Unnormalised numerator of the four-tile 2×2 cell average. -/
def cellWeight (radius : Radius) (ox oy : Int) : Nat :=
  weight radius ox oy +
  weight radius (ox - 1) oy +
  weight radius ox (oy - 1) +
  weight radius (ox - 1) (oy - 1)

/--
Round-half-up of `1,000,000 * K`.  Since `K = n / (4W)`, adding `2W`
before natural-number division is exactly `floor(x + 0.5)`.
-/
def kernelMicro (radius : Radius) (ox oy : Int) : Nat :=
  (1_000_000 * cellWeight radius ox oy + 2 * weightSum radius) /
    (4 * weightSum radius)

/-- A window which includes every nonzero cell-kernel offset. -/
def kernelAxis (radius : Radius) : List Int :=
  (List.range (2 * Radius.toNat radius + 3)).map
    (fun n : Nat => (n : Int) - (Radius.toNat radius : Int) - 1)

def kernelOffsets (radius : Radius) : List (Int × Int) :=
  (kernelAxis radius).flatMap
    (fun x => (kernelAxis radius).map (fun y => (x, y)))

def sumCellWeight (radius : Radius) : Nat :=
  (kernelOffsets radius).foldl
    (fun total point => total + cellWeight radius point.1 point.2) 0

def sumKernelMicro (radius : Radius) : Nat :=
  (kernelOffsets radius).foldl
    (fun total point => total + kernelMicro radius point.1 point.2) 0

/-- Signed numerator error: `4W * ΣK_micro - 1,000,000 * ΣcellWeight`. -/
def kernelQuantizationError (radius : Radius) : Int :=
  4 * (weightSum radius : Int) * (sumKernelMicro radius : Int) -
    1_000_000 * (sumCellWeight radius : Int)

/-- Radius four has exactly the 57 nonzero support points specified by Diggy. -/
theorem radius4_nonzero_count : (nonzeroWeightOffsets .R4).length = 57 := by
  native_decide

/-- Radius four's unnormalised support mass is exactly 140. -/
theorem radius4_weight_sum : weightSum .R4 = 140 := by
  native_decide

theorem weightSum_positive (radius : Radius) : 0 < weightSum radius := by
  cases radius <;> native_decide

theorem kernelMicro_nonneg (radius : Radius) (ox oy : Int) :
    0 ≤ kernelMicro radius ox oy := by
  exact Nat.zero_le _

/-- Fourfold duplication of support mass in all four tile samples. -/
theorem sumCellWeight_eq_four_mass (radius : Radius) :
    sumCellWeight radius = 4 * weightSum radius := by
  cases radius <;> native_decide

/--
The aggregate round-half-up error is at most half a quantum per window entry.
This deliberately uses the full finite evaluation window, including zeroes,
so the bound is simple and does not depend on a separate sparsity theorem.
-/
theorem kernel_total_quantization_error_bound (radius : Radius) :
    Int.natAbs (kernelQuantizationError radius) ≤
      2 * weightSum radius * (kernelOffsets radius).length := by
  cases radius <;> native_decide

theorem neg_square (x : Int) : (-x) * (-x) = x * x := by
  rw [Int.neg_mul, Int.mul_neg, Int.neg_neg]

theorem weight_neg_x (radius : Radius) (x y : Int) :
    weight radius x y = weight radius (-x) y := by
  simp [weight, distanceSquared, scaledRadiusSquared, neg_square]
  rfl

theorem weight_neg_y (radius : Radius) (x y : Int) :
    weight radius x y = weight radius x (-y) := by
  simp [weight, distanceSquared, scaledRadiusSquared, neg_square]
  rfl

theorem weight_central (radius : Radius) (x y : Int) :
    weight radius x y = weight radius (-x) (-y) := by
  simp [weight, distanceSquared, scaledRadiusSquared, neg_square]
  rfl

theorem weight_swap (radius : Radius) (x y : Int) :
    weight radius x y = weight radius y x := by
  simp [weight, distanceSquared, scaledRadiusSquared, Int.add_comm]

theorem cellWeight_swap (radius : Radius) (ox oy : Int) :
    cellWeight radius ox oy = cellWeight radius oy ox := by
  simp only [cellWeight, weight_swap]
  omega

theorem cellWeight_central (radius : Radius) (ox oy : Int) :
    cellWeight radius ox oy = cellWeight radius (1 - ox) (1 - oy) := by
  have hx0 : (1 : Int) - ox = -(ox - 1) := by omega
  have hx1 : (1 : Int) - ox - 1 = -ox := by omega
  have hy0 : (1 : Int) - oy = -(oy - 1) := by omega
  have hy1 : (1 : Int) - oy - 1 = -oy := by omega
  unfold cellWeight
  rw [hx1, hx0, hy1, hy0]
  simp only [← weight_central]
  omega

theorem kernelMicro_swap (radius : Radius) (ox oy : Int) :
    kernelMicro radius ox oy = kernelMicro radius oy ox := by
  unfold kernelMicro
  rw [cellWeight_swap radius ox oy]

/-- Central inversion through the centre of the 2×2 cell. -/
theorem kernelMicro_central (radius : Radius) (ox oy : Int) :
    kernelMicro radius ox oy = kernelMicro radius (1 - ox) (1 - oy) := by
  unfold kernelMicro
  rw [cellWeight_central radius ox oy]

theorem cellWeight_mirror_x (radius : Radius) (ox oy : Int) :
    cellWeight radius ox oy = cellWeight radius (1 - ox) oy := by
  have hx0 : (1 : Int) - ox = -(ox - 1) := by omega
  have hx1 : (1 : Int) - ox - 1 = -ox := by omega
  unfold cellWeight
  rw [hx1, hx0]
  simp only [← weight_neg_x]
  omega

/-- Mirror symmetry across the vertical centre line of the 2×2 cell. -/
theorem kernelMicro_mirror_x (radius : Radius) (ox oy : Int) :
    kernelMicro radius ox oy = kernelMicro radius (1 - ox) oy := by
  unfold kernelMicro
  rw [cellWeight_mirror_x radius ox oy]

/-- Factorio quality levels: 0/1/2/3/5 for normal/uncommon/rare/epic/legendary. -/
inductive Quality where
  | normal | uncommon | rare | epic | legendary
  deriving DecidableEq, Repr

namespace Quality

def level : Quality → Nat
  | .normal => 0
  | .uncommon => 1
  | .rare => 2
  | .epic => 3
  | .legendary => 5

def rank : Quality → Nat
  | .normal => 0
  | .uncommon => 1
  | .rare => 2
  | .epic => 3
  | .legendary => 4

/-- Stone-wall radius per quality tier (the canonical quality vector). -/
def radius : Quality → Nat
  | .normal => 7
  | .uncommon => 8
  | .rare => 9
  | .epic => 11
  | .legendary => 13

/-- Stone-wall strength per quality tier. -/
def strength : Quality → Nat
  | .normal => 80
  | .uncommon => 95
  | .rare => 110
  | .epic => 140
  | .legendary => 180

def all : List Quality := [.normal, .uncommon, .rare, .epic, .legendary]

end Quality

/-- Lua `Stress.quality_rank`: clamp Factorio levels 0/1/2/3/5 to ranks 0..4.
`Int.toNat` maps non-positive values to zero, and `min 4` maps 4/5 (and above)
to the legendary rank. -/
def qualityRank (level : Int) : Nat :=
  min 4 level.toNat

theorem qualityRank_of_quality (quality : Quality) :
    qualityRank (quality.level : Int) = quality.rank := by
  cases quality <;> decide

theorem qualityRank_le_four (level : Int) : qualityRank level ≤ 4 := by
  exact Nat.min_le_left _ _

theorem qualityRank_stone_wall_levels :
    qualityRank 0 = 0 ∧ qualityRank 1 = 1 ∧ qualityRank 2 = 2 ∧
    qualityRank 3 = 3 ∧ qualityRank 4 = 4 ∧ qualityRank 5 = 4 := by
  decide

inductive SupportKind where
  | stoneWall
  | smallElectricPole
  | mediumElectricPole
  | bigElectricPole
  | substation
  | gate
  | market
  | nuclearReactor
  deriving DecidableEq, Repr

namespace SupportKind

def all : List SupportKind :=
  [.stoneWall, .smallElectricPole, .mediumElectricPole, .bigElectricPole,
   .substation, .gate, .market, .nuclearReactor]

def luaName : SupportKind → String
  | .stoneWall => "stone-wall"
  | .smallElectricPole => "small-electric-pole"
  | .mediumElectricPole => "medium-electric-pole"
  | .bigElectricPole => "big-electric-pole"
  | .substation => "substation"
  | .gate => "gate"
  | .market => "market"
  | .nuclearReactor => "nuclear-reactor"

end SupportKind

structure SupportSpec where
  radii : List Nat
  strengths : List Nat
  deriving DecidableEq, Repr

/-- Exact `Rules.STRESS.SUPPORT` table from Lua. -/
def supportSpec : SupportKind → SupportSpec
  | .stoneWall =>
      { radii := [7, 8, 9, 11, 13], strengths := [80, 95, 110, 140, 180] }
  | .smallElectricPole =>
      { radii := [4, 5, 6, 7, 8], strengths := [80, 85, 90, 100, 110] }
  | .mediumElectricPole =>
      { radii := [5, 6, 7, 8, 9], strengths := [80, 90, 100, 115, 130] }
  | .bigElectricPole =>
      { radii := [6, 7, 8, 10, 11], strengths := [80, 100, 120, 150, 180] }
  | .substation =>
      { radii := [5, 6, 7, 8, 10], strengths := [80, 90, 100, 115, 140] }
  | .gate =>
      { radii := [4, 5, 6, 7, 8], strengths := [80, 85, 90, 95, 100] }
  | .market =>
      { radii := [5], strengths := [150] }
  | .nuclearReactor =>
      { radii := [5], strengths := [100] }

/-- Lua `support_spec`: single-tier specs (market/reactor) ignore quality;
multi-tier specs index by clamped quality rank. -/
def SupportSpec.indexFor (spec : SupportSpec) (rank : Nat) : Nat :=
  if 1 < spec.radii.length then min rank (spec.radii.length - 1) else 0

def SupportSpec.radiusAt (spec : SupportSpec) (rank : Nat) : Nat :=
  spec.radii.getD (spec.indexFor rank) 0

def SupportSpec.strengthAt (spec : SupportSpec) (rank : Nat) : Nat :=
  spec.strengths.getD (spec.indexFor rank) 0

def supportRadius (kind : SupportKind) (rank : Nat) : Nat :=
  (supportSpec kind).radiusAt rank

def supportStrength (kind : SupportKind) (rank : Nat) : Nat :=
  (supportSpec kind).strengthAt rank

/-- Lua `Stress.quality_radius(level, name)` for a known support kind. -/
def qualityRadiusFor (kind : SupportKind) (level : Int) : Nat :=
  supportRadius kind (qualityRank level)

/-- Lua `Stress.quality_strength(level, name)` for a known support kind. -/
def qualityStrengthFor (kind : SupportKind) (level : Int) : Nat :=
  supportStrength kind (qualityRank level)

/-- Lua fallback radius for an unknown support name (`C.NATURAL_RADIUS`). -/
def naturalRadius : Nat := 4

def maxSupportRadius : Nat := 13

def baseRadius : Nat := 4

/-- Lua `Stress.quality_radius` / `quality_strength` fallback for unknown names. -/
def qualityRadiusOrDefault (kind : Option SupportKind) (level : Int) : Nat :=
  match kind with
  | some supportKind => qualityRadiusFor supportKind level
  | none => naturalRadius

def qualityStrengthOrDefault (kind : Option SupportKind) (level : Int) : Nat :=
  match kind with
  | some supportKind => qualityStrengthFor supportKind level
  | none => 0

theorem support_table_stone_wall :
    (supportSpec .stoneWall).radii = [7, 8, 9, 11, 13] ∧
    (supportSpec .stoneWall).strengths = [80, 95, 110, 140, 180] := by decide

theorem support_table_small_pole :
    (supportSpec .smallElectricPole).radii = [4, 5, 6, 7, 8] ∧
    (supportSpec .smallElectricPole).strengths = [80, 85, 90, 100, 110] := by decide

theorem support_table_medium_pole :
    (supportSpec .mediumElectricPole).radii = [5, 6, 7, 8, 9] ∧
    (supportSpec .mediumElectricPole).strengths = [80, 90, 100, 115, 130] := by decide

theorem support_table_big_pole :
    (supportSpec .bigElectricPole).radii = [6, 7, 8, 10, 11] ∧
    (supportSpec .bigElectricPole).strengths = [80, 100, 120, 150, 180] := by decide

theorem support_table_substation :
    (supportSpec .substation).radii = [5, 6, 7, 8, 10] ∧
    (supportSpec .substation).strengths = [80, 90, 100, 115, 140] := by decide

theorem support_table_gate :
    (supportSpec .gate).radii = [4, 5, 6, 7, 8] ∧
    (supportSpec .gate).strengths = [80, 85, 90, 95, 100] := by decide

theorem support_table_market :
    (supportSpec .market).radii = [5] ∧
    (supportSpec .market).strengths = [150] := by decide

theorem support_table_nuclear_reactor :
    (supportSpec .nuclearReactor).radii = [5] ∧
    (supportSpec .nuclearReactor).strengths = [100] := by decide

theorem support_kind_all_length : SupportKind.all.length = 8 := by decide

theorem stone_wall_quality_radius_exact (quality : Quality) :
    qualityRadiusFor .stoneWall (quality.level : Int) = quality.radius := by
  cases quality <;> decide

theorem stone_wall_quality_strength_exact (quality : Quality) :
    qualityStrengthFor .stoneWall (quality.level : Int) = quality.strength := by
  cases quality <;> decide

theorem stone_wall_quality_levels :
    qualityRadiusFor .stoneWall 0 = 7 ∧ qualityRadiusFor .stoneWall 1 = 8 ∧
    qualityRadiusFor .stoneWall 2 = 9 ∧ qualityRadiusFor .stoneWall 3 = 11 ∧
    qualityRadiusFor .stoneWall 4 = 13 ∧ qualityRadiusFor .stoneWall 5 = 13 := by
  decide

theorem market_quality_independent :
    qualityRadiusFor .market 0 = 5 ∧ qualityRadiusFor .market 5 = 5 ∧
    qualityStrengthFor .market 0 = 150 ∧ qualityStrengthFor .market 5 = 150 := by
  decide

theorem nuclear_reactor_quality_independent :
    qualityRadiusFor .nuclearReactor 0 = 5 ∧ qualityRadiusFor .nuclearReactor 5 = 5 ∧
    qualityStrengthFor .nuclearReactor 0 = 100 ∧ qualityStrengthFor .nuclearReactor 5 = 100 := by
  decide

theorem quality_radius_monotone {a b : Quality} (h : a.rank ≤ b.rank) :
    a.radius ≤ b.radius := by
  cases a <;> cases b <;> simp_all [Quality.rank, Quality.radius]

theorem quality_radius_allowed (quality : Quality) :
    quality.radius = 7 ∨ quality.radius = 8 ∨ quality.radius = 9 ∨
    quality.radius = 11 ∨ quality.radius = 13 := by
  cases quality <;> decide

theorem support_radius_at_quality_le_max (kind : SupportKind) (quality : Quality) :
    supportRadius kind quality.rank ≤ maxSupportRadius := by
  cases kind <;> cases quality <;> decide

theorem support_strength_at_quality_le_180 (kind : SupportKind) (quality : Quality) :
    supportStrength kind quality.rank ≤ 180 := by
  cases kind <;> cases quality <;> decide

theorem support_strength_at_quality_ge_80 (kind : SupportKind) (quality : Quality) :
    80 ≤ supportStrength kind quality.rank := by
  cases kind <;> cases quality <;> decide

theorem support_radius_monotone (kind : SupportKind) (a b : Quality)
    (h : a.rank ≤ b.rank) :
    supportRadius kind a.rank ≤ supportRadius kind b.rank := by
  cases kind <;> cases a <;> cases b <;>
    simp_all [Quality.rank, supportRadius, supportSpec, SupportSpec.radiusAt,
      SupportSpec.indexFor] <;> decide

theorem support_strength_monotone (kind : SupportKind) (a b : Quality)
    (h : a.rank ≤ b.rank) :
    supportStrength kind a.rank ≤ supportStrength kind b.rank := by
  cases kind <;> cases a <;> cases b <;>
    simp_all [Quality.rank, supportStrength, supportSpec, SupportSpec.strengthAt,
      SupportSpec.indexFor] <;> decide

theorem unknown_quality_defaults (level : Int) :
    qualityRadiusOrDefault none level = 4 ∧
    qualityStrengthOrDefault none level = 0 := by
  simp [qualityRadiusOrDefault, qualityStrengthOrDefault, naturalRadius]

/-- Natural rocks: big = 40 centi, huge = 60 centi, both radius 4. -/
inductive NaturalKind where
  | big | huge
  deriving DecidableEq, Repr

def NaturalKind.strength : NaturalKind → Nat
  | .big => 40
  | .huge => 60

def NaturalKind.radius (_ : NaturalKind) : Nat := naturalRadius

theorem natural_constants_exact :
    NaturalKind.big.strength = 40 ∧ NaturalKind.huge.strength = 60 ∧
    NaturalKind.big.radius = 4 ∧ NaturalKind.huge.radius = 4 := by
  decide

/-- Trees: each tree contributes 20 centi, capped at 60 per tile, radius 4. -/
def treeStrength : Nat := 20

def treeCapPerTile : Nat := 60

def treeRadius : Nat := 4

def treeGroupStrength (count : Nat) : Nat :=
  min treeCapPerTile (count * treeStrength)

theorem tree_constants_exact :
    treeStrength = 20 ∧ treeCapPerTile = 60 ∧ treeRadius = 4 := by
  decide

theorem treeGroupStrength_le_cap (count : Nat) :
    treeGroupStrength count ≤ treeCapPerTile := by
  unfold treeGroupStrength treeCapPerTile
  omega

theorem treeGroupStrength_zero : treeGroupStrength 0 = 0 := by decide
theorem treeGroupStrength_one : treeGroupStrength 1 = 20 := by decide
theorem treeGroupStrength_two : treeGroupStrength 2 = 40 := by decide
theorem treeGroupStrength_three : treeGroupStrength 3 = 60 := by decide
theorem treeGroupStrength_four : treeGroupStrength 4 = 60 := by decide

theorem treeGroupStrength_cap (count : Nat) (h : 3 ≤ count) :
    treeGroupStrength count = 60 := by
  unfold treeGroupStrength treeCapPerTile treeStrength
  have hle : 60 ≤ count * 20 := by omega
  exact Nat.min_eq_left hle

theorem treeGroupStrength_monotone {a b : Nat} (h : a ≤ b) :
    treeGroupStrength a ≤ treeGroupStrength b := by
  unfold treeGroupStrength treeCapPerTile treeStrength
  omega

/-- Floor tile support in centi-strength, exactly matching `Rules.STRESS.FLOORS`.
Unknown or non-floor tiles contribute zero. -/
def floorStrengthForName (tileName : String) : Nat :=
  if tileName == "stone-brick" || tileName == "stone-path" ||
      tileName == "frozen-stone-path" then 60
  else if tileName == "concrete" || tileName == "hazard-concrete-left" ||
      tileName == "hazard-concrete-right" || tileName == "frozen-concrete" ||
      tileName == "frozen-hazard-concrete-left" ||
      tileName == "frozen-hazard-concrete-right" then 80
  else if tileName == "refined-concrete" ||
      tileName == "refined-hazard-concrete-left" ||
      tileName == "refined-hazard-concrete-right" ||
      tileName == "frozen-refined-concrete" ||
      tileName == "frozen-refined-hazard-concrete-left" ||
      tileName == "frozen-refined-hazard-concrete-right" then 120
  else 0

theorem floor_table_exact :
    floorStrengthForName "stone-brick" = 60 ∧
    floorStrengthForName "stone-path" = 60 ∧
    floorStrengthForName "frozen-stone-path" = 60 ∧
    floorStrengthForName "concrete" = 80 ∧
    floorStrengthForName "hazard-concrete-left" = 80 ∧
    floorStrengthForName "hazard-concrete-right" = 80 ∧
    floorStrengthForName "frozen-concrete" = 80 ∧
    floorStrengthForName "frozen-hazard-concrete-left" = 80 ∧
    floorStrengthForName "frozen-hazard-concrete-right" = 80 ∧
    floorStrengthForName "refined-concrete" = 120 ∧
    floorStrengthForName "refined-hazard-concrete-left" = 120 ∧
    floorStrengthForName "refined-hazard-concrete-right" = 120 ∧
    floorStrengthForName "frozen-refined-concrete" = 120 ∧
    floorStrengthForName "frozen-refined-hazard-concrete-left" = 120 ∧
    floorStrengthForName "frozen-refined-hazard-concrete-right" = 120 ∧
    floorStrengthForName "dirt-1" = 0 := by
  decide

end Diggy
