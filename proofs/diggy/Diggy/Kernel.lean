/-
  Diggy support kernels, using only Lean's core library.

  The rational inequalities in the design are multiplied by their positive
  denominators.  Thus no floating point or rational-number approximation is
  involved in deciding ring membership.  `kernelMicro` is exactly
  floor(1,000,000 * cellWeight / (4 * weightSum) + 1/2).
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

/-- The design's quality levels; level four is not a Factorio quality tier. -/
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

def radius : Quality → Radius
  | .normal => .R5
  | .uncommon => .R6
  | .rare => .R7
  | .epic => .R8
  | .legendary => .R10

def all : List Quality := [.normal, .uncommon, .rare, .epic, .legendary]

end Quality

def qualityRangeForLevel (level : Nat) : Nat := min 10 (5 + level)

theorem quality_range_exact (quality : Quality) :
    qualityRangeForLevel quality.level = quality.radius.toNat := by
  cases quality <;> decide

theorem quality_range_monotone {a b : Nat} (h : a ≤ b) :
    qualityRangeForLevel a ≤ qualityRangeForLevel b := by
  simp only [qualityRangeForLevel]
  omega

theorem quality_radius_monotone {a b : Quality} (h : a.rank ≤ b.rank) :
    a.radius.toNat ≤ b.radius.toNat := by
  cases a <;> cases b <;> simp_all [Quality.rank, Quality.radius, Radius.toNat]

theorem quality_radius_allowed (quality : Quality) :
    quality.radius.toNat = 5 ∨ quality.radius.toNat = 6 ∨
    quality.radius.toNat = 7 ∨ quality.radius.toNat = 8 ∨
    quality.radius.toNat = 10 := by
  cases quality <;> decide

end Diggy
