import Diggy.Kernel

namespace Diggy

/-- Fixed-point scale used by the Lua stress pipeline (`Rules.STRESS.MICRO`). -/
def micro : Int := 1_000_000

def loadCenti : Int := 400
def nearCenti : Int := 330
def collapseCenti : Int := 357

/--
A fixed-point support contribution pair used by the canonical stress vectors:
`strengthCenti * supportMicro`.  A hard-circle hit contributes its full
centi-strength, i.e. `supportMicro = micro`; no kernel weight is applied.
-/
structure Support where
  strengthCenti : Int
  supportMicro : Int
  deriving DecidableEq, Repr

def supportTerm (support : Support) : Int :=
  support.strengthCenti * support.supportMicro

def supportSum (supports : List Support) : Int :=
  (supports.map supportTerm).sum

/-- One hard-circle hit contributes the full strength with multiplier `micro`. -/
def fullSupport (strengthCenti : Int) : Support :=
  { strengthCenti := strengthCenti, supportMicro := micro }

theorem fullSupport_term (strengthCenti : Int) :
    supportTerm (fullSupport strengthCenti) = strengthCenti * micro := rfl

/-- The exact integer stress expression from design §2.6. -/
def stress (openMicro : Int) (supports : List Support) (floorCenti : Int) : Int :=
  loadCenti * openMicro - supportSum supports - floorCenti * micro

def warningThreshold : Int := nearCenti * micro
def collapseThreshold : Int := collapseCenti * micro

abbrev warns (value : Int) : Prop := value > warningThreshold
abbrev collapses (value : Int) : Prop := value > collapseThreshold

/-- 应力下限为 0：支撑与地板叠加超出开放度负荷的部分不再记为负值，
与 Lua `Stress.score` 的 `max(0, raw)` 钳制一致。 -/
def clampedStress (openMicro : Int) (supports : List Support) (floorCenti : Int) : Int :=
  max 0 (stress openMicro supports floorCenti)

theorem clampedStress_nonneg (openMicro floorCenti : Int) (supports : List Support) :
    0 ≤ clampedStress openMicro supports floorCenti := Int.le_max_left 0 _

theorem clampedStress_eq_of_nonneg {openMicro floorCenti : Int} (supports : List Support)
    (h : 0 ≤ stress openMicro supports floorCenti) :
    clampedStress openMicro supports floorCenti = stress openMicro supports floorCenti :=
  Int.max_eq_right h

theorem clampedStress_eq_zero_of_nonpos {openMicro floorCenti : Int} (supports : List Support)
    (h : stress openMicro supports floorCenti ≤ 0) :
    clampedStress openMicro supports floorCenti = 0 := Int.max_eq_left h

theorem clampedStress_le_of_le {openMicro floorCenti c : Int} (supports : List Support)
    (h : stress openMicro supports floorCenti ≤ c) (hc : 0 ≤ c) :
    clampedStress openMicro supports floorCenti ≤ c := (Int.max_le).2 ⟨hc, h⟩

/-- 两个阈值都为正，钳制不改变警示与塌方判定。 -/
theorem warns_clamped_iff {openMicro floorCenti : Int} (supports : List Support) :
    warns (clampedStress openMicro supports floorCenti) ↔ warns (stress openMicro supports floorCenti) := by
  unfold warns clampedStress warningThreshold
  have hT : (0:Int) ≤ nearCenti * micro := by unfold nearCenti micro; omega
  by_cases h : stress openMicro supports floorCenti ≤ 0
  · rw [Int.max_eq_left h]; omega
  · rw [Int.max_eq_right (by omega)]

theorem collapses_clamped_iff {openMicro floorCenti : Int} (supports : List Support) :
    collapses (clampedStress openMicro supports floorCenti) ↔ collapses (stress openMicro supports floorCenti) := by
  unfold collapses clampedStress collapseThreshold
  have hT : (0:Int) ≤ collapseCenti * micro := by unfold collapseCenti micro; omega
  by_cases h : stress openMicro supports floorCenti ≤ 0
  · rw [Int.max_eq_left h]; omega
  · rw [Int.max_eq_right (by omega)]

theorem stress_same_geometry (openMicro : Int) (supports : List Support)
    (floorCenti : Int) :
    stress openMicro supports floorCenti = stress openMicro supports floorCenti := by
  rfl

theorem stress_congr {openA openB floorA floorB : Int}
    {supportsA supportsB : List Support}
    (hopen : openA = openB) (hsupports : supportsA = supportsB)
    (hfloor : floorA = floorB) :
    stress openA supportsA floorA = stress openB supportsB floorB := by
  subst openB
  subst supportsB
  subst floorB
  rfl

/-- Adding one nonnegative support contribution cannot increase stress. -/
theorem stress_add_support_not_increase (openMicro floorCenti : Int)
    (supports : List Support) (support : Support)
    (hnonnegative : 0 ≤ supportTerm support) :
    stress openMicro (supports ++ [support]) floorCenti ≤
      stress openMicro supports floorCenti := by
  simp only [stress, supportSum, List.map_append, List.map_singleton,
    List.sum_append, List.sum_singleton]
  omega

/-- Removing a nonnegative support cannot decrease stress. -/
theorem stress_remove_support_not_decrease (openMicro floorCenti : Int)
    (supports : List Support) (support : Support)
    (hnonnegative : 0 ≤ supportTerm support) :
    stress openMicro (supports ++ [support]) floorCenti ≤
      stress openMicro supports floorCenti := by
  exact stress_add_support_not_increase openMicro floorCenti supports support hnonnegative

/-- The same inequality phrased as a before/after-deletion comparison. -/
theorem stress_after_deletion_not_lower (openMicro floorCenti : Int)
    (supports : List Support) (support : Support)
    (hnonnegative : 0 ≤ supportTerm support) :
    stress openMicro (supports ++ [support]) floorCenti ≤
      stress openMicro supports floorCenti := by
  exact stress_remove_support_not_decrease openMicro floorCenti supports support hnonnegative

theorem supportTerm_nonneg (support : Support)
    (hstrength : 0 ≤ support.strengthCenti) (hmicro : 0 ≤ support.supportMicro) :
    0 ≤ supportTerm support := by
  exact Int.mul_nonneg hstrength hmicro

/--
Quantize a 1×1 entity tile centre into Lua's half-grid fixed point:
`floor((x + 0.5) * 2 + 0.5) = 2*x + 1`.
-/
def tileCenter2 (tile : Int) : Int :=
  2 * tile + 1

/--
Exact integer hard-circle test from `stress.lua`.  `centerX2` and `centerY2`
are the already-quantized `floor(p*2+0.5)` coordinates; the 2×2 cell centre is
`(cellX+1, cellY+1)`, doubled to `(2*(cellX+1), 2*(cellY+1))`.  The radius
limit is compared in the same doubled units: `dx2² + dy2² ≤ (2R)²`.
-/
def supportHitsCell (centerX2 centerY2 radius : Int)
    (cellX cellY : Int) : Bool :=
  let dx2 := centerX2 - 2 * (cellX + 1)
  let dy2 := centerY2 - 2 * (cellY + 1)
  let limit := 2 * radius
  decide (dx2 * dx2 + dy2 * dy2 ≤ limit * limit)

/-- Convenience wrapper for the default 1×1 entity centre `(x+0.5, y+0.5)`. -/
def supportHitsCellTile (supportX supportY radius cellX cellY : Int) : Bool :=
  supportHitsCell (tileCenter2 supportX) (tileCenter2 supportY) radius cellX cellY

/-- Lua `math.floor(px * 2 + 0.5)` on a rational world coordinate. -/
def quantizeHalfCenter (position : Rat) : Int :=
  Rat.floor (position * 2 + 1 / 2)

/-- Exact Lua `support_hits_cell` entry for explicit rational support centres. -/
def supportHitsCellAtPosition (supportX supportY : Rat) (radius cellX cellY : Int) : Bool :=
  supportHitsCell (quantizeHalfCenter supportX) (quantizeHalfCenter supportY)
    radius cellX cellY

/-- A hard-circle support with its quantized half-grid centre. -/
structure HardSupport where
  centerX2 : Int
  centerY2 : Int
  radius : Nat
  strengthCenti : Int
  deriving DecidableEq, Repr

namespace HardSupport

/-- Default 1×1 entity centred in tile `(tileX, tileY)`. -/
def fromTile (tileX tileY : Int) (radius : Nat) (strengthCenti : Int) :
    HardSupport :=
  { centerX2 := tileCenter2 tileX
    centerY2 := tileCenter2 tileY
    radius := radius
    strengthCenti := strengthCenti }

def hits (support : HardSupport) (cellX cellY : Int) : Bool :=
  supportHitsCell support.centerX2 support.centerY2 (support.radius : Int)
    cellX cellY

/-- A hit contributes its full strength; a miss contributes zero. -/
def contribution (support : HardSupport) (cellX cellY : Int) : Int :=
  if support.hits cellX cellY then support.strengthCenti else 0

end HardSupport

/-- Full-strength stacking: sum all hit supports in centi-strength. -/
def supportCentiSum (supports : List HardSupport) (cellX cellY : Int) : Int :=
  (supports.map (fun support => support.contribution cellX cellY)).sum

/-- Convert stacked centi-strength into the fixed-point micro term. -/
def supportMicroSum (supports : List HardSupport) (cellX cellY : Int) : Int :=
  supportCentiSum supports cellX cellY * micro

/-- Stress computed from the hard-circle geometry at `(cellX, cellY)`. -/
def geometryStress (openMicro floorCenti : Int)
    (supports : List HardSupport) (cellX cellY : Int) : Int :=
  loadCenti * openMicro - supportMicroSum supports cellX cellY - floorCenti * micro

theorem supportMicroSum_eq_centi_mul (supports : List HardSupport)
    (cellX cellY : Int) :
    supportMicroSum supports cellX cellY =
      supportCentiSum supports cellX cellY * micro := rfl

theorem supportCentiSum_append (supports : List HardSupport)
    (support : HardSupport) (cellX cellY : Int) :
    supportCentiSum (supports ++ [support]) cellX cellY =
      supportCentiSum supports cellX cellY + support.contribution cellX cellY := by
  simp [supportCentiSum, List.map_append, List.sum_append]

theorem supportCentiSum_single (support : HardSupport) (cellX cellY : Int) :
    supportCentiSum [support] cellX cellY = support.contribution cellX cellY := by
  simp [supportCentiSum]

theorem geometryStress_add_support_not_increase (openMicro floorCenti cellX cellY : Int)
    (supports : List HardSupport) (support : HardSupport)
    (hnonnegative : 0 ≤ support.contribution cellX cellY) :
    geometryStress openMicro floorCenti (supports ++ [support]) cellX cellY ≤
      geometryStress openMicro floorCenti supports cellX cellY := by
  unfold geometryStress supportMicroSum
  rw [supportCentiSum_append]
  have hsum : supportCentiSum supports cellX cellY ≤
      supportCentiSum supports cellX cellY + support.contribution cellX cellY := by
    omega
  have hmul : supportCentiSum supports cellX cellY * micro ≤
      (supportCentiSum supports cellX cellY + support.contribution cellX cellY) * micro :=
    Int.mul_le_mul_of_nonneg_right hsum (by unfold micro; omega)
  omega

private theorem list_sum_map_mul {α : Type} (values : List α) (f : α → Int) (scale : Int) :
    (values.map (fun value => f value * scale)).sum =
      (values.map f).sum * scale := by
  induction values with
  | nil => simp
  | cons value rest ih =>
      simp [ih]
      rw [Int.add_mul]

theorem geometryStress_eq_stress (openMicro floorCenti cellX cellY : Int)
    (supports : List HardSupport) :
    geometryStress openMicro floorCenti supports cellX cellY =
      stress openMicro
        (supports.map (fun support => fullSupport (support.contribution cellX cellY)))
        floorCenti := by
  unfold geometryStress supportMicroSum supportCentiSum stress supportSum
  simp only [supportTerm, fullSupport, List.map_map, Function.comp_def]
  rw [list_sum_map_mul supports (fun support => support.contribution cellX cellY) micro]

theorem supportCentiSum_nonneg (supports : List HardSupport) (cellX cellY : Int)
    (h : ∀ support ∈ supports, 0 ≤ support.contribution cellX cellY) :
    0 ≤ supportCentiSum supports cellX cellY := by
  unfold supportCentiSum
  induction supports with
  | nil => simp
  | cons support rest ih =>
      simp only [List.map_cons, List.sum_cons]
      have hhead : 0 ≤ support.contribution cellX cellY := h support (by simp)
      have hrest : 0 ≤ (rest.map (fun item => item.contribution cellX cellY)).sum :=
        ih (fun item hitem => h item (by simp [hitem]))
      omega

theorem supportCentiSum_full_strength (supports : List HardSupport) (cellX cellY : Int)
    (hall : ∀ support ∈ supports, support.hits cellX cellY = true) :
    supportCentiSum supports cellX cellY =
      (supports.map (fun support => support.strengthCenti)).sum := by
  unfold supportCentiSum HardSupport.contribution
  induction supports with
  | nil => simp
  | cons support rest ih =>
      simp only [List.map_cons, List.sum_cons]
      have hhead : support.hits cellX cellY = true := hall support (by simp)
      have hrest : ∀ item ∈ rest, item.hits cellX cellY = true := by
        intro item hitem
        exact hall item (by simp [hitem])
      simp [hhead, ih hrest]

/-- Boundary cases mirroring the Lua `support_hits_cell` checks. -/
theorem hard_circle_r7_tile_boundary_in :
    supportHitsCellTile 7 0 7 0 0 = true := by native_decide

theorem hard_circle_r7_tile_boundary_out :
    supportHitsCellTile 8 0 7 0 0 = false := by native_decide

theorem hard_circle_r7_quantized_boundary_in :
    supportHitsCell 16 2 7 0 0 = true := by native_decide

theorem hard_circle_r7_quantized_boundary_out :
    supportHitsCell 16 3 7 0 0 = false := by native_decide

theorem hard_circle_r5_6_8_10_boundary_in :
    supportHitsCell 8 10 5 0 0 = true := by native_decide

theorem hard_circle_r5_6_9_10_boundary_out :
    supportHitsCell 8 11 5 0 0 = false := by native_decide

theorem hard_circle_2x2_center_hit :
    supportHitsCell 2 2 5 0 0 = true := by native_decide

theorem hard_circle_quantize_half_center :
    quantizeHalfCenter (31 / 4 : Rat) = 16 ∧
    quantizeHalfCenter (3 / 4 : Rat) = 2 ∧
    quantizeHalfCenter (5 / 4 : Rat) = 3 := by native_decide

theorem hard_circle_r7_position_boundary_in :
    supportHitsCellAtPosition (31 / 4 : Rat) (3 / 4 : Rat) 7 0 0 = true := by
  native_decide

theorem hard_circle_r7_position_boundary_out :
    supportHitsCellAtPosition (31 / 4 : Rat) (5 / 4 : Rat) 7 0 0 = false := by
  native_decide

theorem hard_circle_r5_position_boundary_in :
    supportHitsCellAtPosition (15 / 4 : Rat) (19 / 4 : Rat) 5 0 0 = true := by
  native_decide

theorem hard_circle_r5_position_boundary_out :
    supportHitsCellAtPosition (15 / 4 : Rat) (21 / 4 : Rat) 5 0 0 = false := by
  native_decide

theorem hard_circle_2x2_center_position_hit :
    supportHitsCellAtPosition (1 : Rat) (1 : Rat) 5 0 0 = true := by
  native_decide

/-- Legendary stone wall R13 reaches a 12-tile-away cell; normal R7 does not. -/
theorem legendary_wall_r13_hits_twelve_tiles :
    (HardSupport.fromTile 833 801 13 180).hits 820 800 = true := by native_decide

theorem normal_wall_r7_misses_twelve_tiles :
    (HardSupport.fromTile 833 801 7 80).hits 820 800 = false := by native_decide

/-- Stone wall S80/R7 and medium pole S80/R5 hit; small pole S80/R4 misses. -/
private def stackingExampleSupports : List HardSupport :=
  [ HardSupport.fromTile 0 0 7 80,
    HardSupport.fromTile 1 1 5 80,
    HardSupport.fromTile 5 5 4 80 ]

theorem stacking_example_centi :
    supportCentiSum stackingExampleSupports 0 0 = 160 := by native_decide

theorem stacking_example_micro :
    supportMicroSum stackingExampleSupports 0 0 = 160 * micro := by
  unfold supportMicroSum
  rw [stacking_example_centi]

theorem stacking_example_stress :
    geometryStress 0 0 stackingExampleSupports 0 0 = -160 * micro := by
  unfold geometryStress
  rw [stacking_example_micro]
  unfold loadCenti
  omega

/-- Guarantee rule: every SUPPORT-table support that hits a fully open cell
(load 400, `open_micro = 1,000,000`, no floor) pushes stress to at most 3.20.
The position is arbitrary: a hit contributes the full table strength. -/
theorem support_hit_full_open_stress_le_320 (kind : SupportKind) (quality : Quality)
    (support : HardSupport) (cellX cellY : Int)
    (hstrength : support.strengthCenti = supportStrength kind quality.rank)
    (hhit : support.hits cellX cellY = true) :
    geometryStress 1_000_000 0 [support] cellX cellY ≤ 320 * micro := by
  have hge : 80 ≤ support.strengthCenti := by
    rw [hstrength]
    have htable := support_strength_at_quality_ge_80 kind quality
    omega
  have hmul : 80 * micro ≤ support.strengthCenti * micro :=
    Int.mul_le_mul_of_nonneg_right hge (by unfold micro; omega)
  unfold geometryStress supportMicroSum supportCentiSum
  simp [HardSupport.contribution, hhit]
  unfold loadCenti micro at hmul ⊢
  omega

/-- Gleba is the only exempt surface; exempt cells always score zero. -/
def isExemptSurface (surfaceName : String) : Bool :=
  surfaceName == "gleba"

theorem exempt_surfaces_exact :
    isExemptSurface "gleba" = true ∧
    isExemptSurface "nauvis" = false ∧
    isExemptSurface "vulcanus" = false ∧
    isExemptSurface "fulgora" = false ∧
    isExemptSurface "aquilo" = false := by
  decide

def computeCellStress (surfaceName : String) (openMicro floorCenti : Int)
    (supports : List HardSupport) (cellX cellY : Int) : Int :=
  if isExemptSurface surfaceName then 0
  else geometryStress openMicro floorCenti supports cellX cellY

theorem exempt_surface_stress_zero (surfaceName : String) (openMicro floorCenti : Int)
    (supports : List HardSupport) (cellX cellY : Int)
    (h : isExemptSurface surfaceName = true) :
    computeCellStress surfaceName openMicro floorCenti supports cellX cellY = 0 := by
  simp [computeCellStress, h]

theorem gleba_stress_zero (openMicro floorCenti : Int)
    (supports : List HardSupport) (cellX cellY : Int) :
    computeCellStress "gleba" openMicro floorCenti supports cellX cellY = 0 := by
  simp [computeCellStress, isExemptSurface]

theorem collapse_strictly_above_threshold :
    ¬collapses collapseThreshold := by
  unfold collapses collapseThreshold
  omega

theorem collapse_one_micro_above :
    collapses (collapseThreshold + 1) := by
  unfold collapses collapseThreshold
  omega

theorem collapse_one_micro_below :
    ¬collapses (collapseThreshold - 1) := by
  unfold collapses collapseThreshold
  omega

theorem warning_one_micro_above :
    warns (warningThreshold + 1) := by
  unfold warns warningThreshold
  omega

theorem warning_at_threshold :
    ¬warns warningThreshold := by
  unfold warns warningThreshold
  omega

theorem collapse_implies_warning {value : Int} (h : collapses value) : warns value := by
  simp only [collapses, collapseThreshold, warns, warningThreshold] at h ⊢
  have hthreshold : nearCenti * micro < collapseCenti * micro := by
    unfold nearCenti collapseCenti micro
    omega
  omega

inductive ExpiryOutcome where
  | cancel | collapse
  deriving DecidableEq, Repr

/-- Expiry consults fresh stress, rather than the value that started the timer. -/
def resolveCountdown (freshStress : Int) : ExpiryOutcome :=
  if freshStress > collapseThreshold then .collapse else .cancel

theorem countdown_cancel_when_supported {freshStress : Int}
    (h : freshStress ≤ collapseThreshold) :
    resolveCountdown freshStress = .cancel := by
  unfold resolveCountdown
  have hnot : ¬freshStress > collapseThreshold := by omega
  rw [ite_eq_right hnot]

theorem countdown_collapses_when_still_hot {freshStress : Int}
    (h : freshStress > collapseThreshold) :
    resolveCountdown freshStress = .collapse := by
  simp [resolveCountdown, h]

/-- 加非负支撑不会让钳制后的应力升高。 -/
theorem clampedStress_add_support_not_increase (openMicro floorCenti : Int)
    (supports : List Support) (support : Support) (hnonnegative : 0 ≤ supportTerm support) :
    clampedStress openMicro (supports ++ [support]) floorCenti ≤
      clampedStress openMicro supports floorCenti := by
  have h := stress_add_support_not_increase openMicro floorCenti supports support hnonnegative
  unfold clampedStress
  exact (Int.max_le).2 ⟨Int.le_max_left _ _, Int.le_trans h (Int.le_max_right _ _)⟩

/-- 钳制不改变到期时的塌方判定。 -/
theorem resolveCountdown_clamped {openMicro floorCenti : Int} (supports : List Support) :
    resolveCountdown (clampedStress openMicro supports floorCenti) =
      resolveCountdown (stress openMicro supports floorCenti) := by
  by_cases h : stress openMicro supports floorCenti > collapseThreshold
  · have h' : collapses (stress openMicro supports floorCenti) := h
    have hc : clampedStress openMicro supports floorCenti > collapseThreshold :=
      (collapses_clamped_iff (openMicro := openMicro) (floorCenti := floorCenti) supports).2 h'
    simp [resolveCountdown, hc, h]
  · have hc : ¬ (clampedStress openMicro supports floorCenti > collapseThreshold) := by
      intro hc
      have hc' : collapses (clampedStress openMicro supports floorCenti) := hc
      apply h
      exact (collapses_clamped_iff (openMicro := openMicro) (floorCenti := floorCenti) supports).1 hc'
    simp [resolveCountdown, hc, h]

/-- 几何应力同样钳制到 0。 -/
def geometryStressClamped (openMicro floorCenti : Int)
    (supports : List HardSupport) (cellX cellY : Int) : Int :=
  max 0 (geometryStress openMicro floorCenti supports cellX cellY)

theorem geometryStressClamped_nonneg (openMicro floorCenti cellX cellY : Int)
    (supports : List HardSupport) :
    0 ≤ geometryStressClamped openMicro floorCenti supports cellX cellY := Int.le_max_left 0 _

/-- 钳制后保证规则仍成立：任一蓝圈支撑命中完全敞开单元时应力 ≤ 3.20。 -/
theorem support_hit_full_open_clamped_stress_le_320 (kind : SupportKind) (quality : Quality)
    (support : HardSupport) (cellX cellY : Int)
    (hstrength : support.strengthCenti = supportStrength kind quality.rank)
    (hhit : support.hits cellX cellY = true) :
    geometryStressClamped 1_000_000 0 [support] cellX cellY ≤ 320 * micro := by
  have h := support_hit_full_open_stress_le_320 kind quality support cellX cellY hstrength hhit
  unfold geometryStressClamped
  exact (Int.max_le).2 ⟨by unfold micro; omega, h⟩

end Diggy
