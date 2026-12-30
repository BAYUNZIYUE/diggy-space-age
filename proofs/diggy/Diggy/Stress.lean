import Diggy.Kernel

namespace Diggy

/-- A support's strength is in centi-strength and its kernel is in micro-units. -/
structure Support where
  strengthCenti : Int
  supportMicro : Int
  deriving DecidableEq, Repr

def supportTerm (support : Support) : Int :=
  support.strengthCenti * support.supportMicro

def supportSum (supports : List Support) : Int :=
  (supports.map supportTerm).sum

/-- The exact integer stress expression from design §2.6. -/
def stress (openMicro : Int) (supports : List Support) (floorCenti : Int) : Int :=
  400 * openMicro - supportSum supports - floorCenti * 1_000_000

def warningThreshold : Int := 330 * 1_000_000
def collapseThreshold : Int := 357 * 1_000_000

abbrev warns (value : Int) : Prop := value > warningThreshold
abbrev collapses (value : Int) : Prop := value > collapseThreshold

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

theorem collapse_strictly_above_threshold :
    ¬collapses collapseThreshold := by
  simp [collapses, collapseThreshold]

theorem collapse_one_micro_above :
    collapses (collapseThreshold + 1) := by
  simp [collapses, collapseThreshold]

theorem collapse_one_micro_below :
    ¬collapses (collapseThreshold - 1) := by
  simp [collapses, collapseThreshold]

theorem warning_one_micro_above :
    warns (warningThreshold + 1) := by
  simp [warns, warningThreshold]

theorem warning_at_threshold :
    ¬warns warningThreshold := by
  simp [warns, warningThreshold]

theorem collapse_implies_warning {value : Int} (h : collapses value) : warns value := by
  simp only [collapses, collapseThreshold] at h
  simp only [warns, warningThreshold]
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

end Diggy
