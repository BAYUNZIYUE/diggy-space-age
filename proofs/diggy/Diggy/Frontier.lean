import Init.Data.List.Sort
import Init.Data.List.Perm

namespace Diggy

abbrev Coord := Int × Int

structure FrontierState where
  opened : List Coord
  awarded : List Coord
  deriving DecidableEq, Repr

structure FirstOpenResult where
  state : FrontierState
  awarded : Bool
  deriving DecidableEq, Repr

/-- Registering an existing open cell neither changes state nor awards resources again. -/
def firstOpen (state : FrontierState) (point : Coord) : FirstOpenResult :=
  if point ∈ state.opened then
    { state := state, awarded := false }
  else
    { state :=
        { opened := point :: state.opened, awarded := point :: state.awarded }
      awarded := true }

theorem firstOpen_state_idempotent (state : FrontierState) (point : Coord) :
    (firstOpen (firstOpen state point).state point).state = (firstOpen state point).state := by
  simp only [firstOpen]
  split <;> simp_all

theorem firstOpen_repeat_does_not_award (state : FrontierState) (point : Coord) :
    (firstOpen (firstOpen state point).state point).awarded = false := by
  simp only [firstOpen]
  split <;> simp_all

theorem firstOpen_existing_does_not_award (state : FrontierState) (point : Coord)
    (hopen : point ∈ state.opened) : firstOpen state point = ⟨state, false⟩ := by
  simp [firstOpen, hopen]

theorem firstOpen_new_awards_once (state : FrontierState) (point : Coord)
    (hnew : point ∉ state.opened) :
    (firstOpen state point).awarded = true ∧
      (firstOpen state point).state.awarded = point :: state.awarded := by
  simp [firstOpen, hnew]

def manhattan (a b : Coord) : Nat :=
  Int.natAbs (a.1 - b.1) + Int.natAbs (a.2 - b.2)

theorem natAbs_add_sub_self (x n : Int) : Int.natAbs (x + n - x) = Int.natAbs n := by
  have h : x + n - x = n := by omega
  rw [h]

theorem natAbs_sub_sub_self (x n : Int) : Int.natAbs (x - n - x) = Int.natAbs n := by
  have h : x - n - x = -n := by omega
  rw [h, Int.natAbs_neg]

theorem natAbs_two : Int.natAbs 2 = 2 := by decide

def cardinalNeighbours (q : Coord) : List Coord :=
  [(q.1 + 1, q.2), (q.1 - 1, q.2), (q.1, q.2 + 1), (q.1, q.2 - 1)]

/-- The complete Manhattan shell of layers one and two (12 points). -/
def twoLayerShell (q : Coord) : List Coord :=
  cardinalNeighbours q ++
    [(q.1 + 2, q.2), (q.1 - 2, q.2), (q.1, q.2 + 2), (q.1, q.2 - 2),
     (q.1 + 1, q.2 + 1), (q.1 + 1, q.2 - 1),
     (q.1 - 1, q.2 + 1), (q.1 - 1, q.2 - 1)]

def rawFrontier (newlyOpened : List Coord) : List Coord :=
  newlyOpened.flatMap twoLayerShell

/-- Lexicographic coordinate order as a Boolean total order. -/
def coordLE (a b : Coord) : Bool :=
  decide (a.1 < b.1 ∨ (a.1 = b.1 ∧ a.2 ≤ b.2))

theorem coordLE_trans (a b c : Coord) (hab : coordLE a b) (hbc : coordLE b c) :
    coordLE a c := by
  simp only [coordLE, decide_eq_true_eq] at *
  omega

theorem coordLE_total (a b : Coord) : coordLE a b || coordLE b a := by
  simp only [Bool.or_eq_true, coordLE, decide_eq_true_eq]
  omega

theorem coordLE_antisymmetric (a b : Coord) (hab : coordLE a b) (hba : coordLE b a) :
    a = b := by
  simp only [coordLE, decide_eq_true_eq] at hab hba
  apply Prod.ext <;> omega

/-- Sorted candidates are the canonical transaction write list. -/
def canonicalFrontier (opened newlyOpened : List Coord) : List Coord :=
  ((rawFrontier newlyOpened).filter
    (fun point => !decide (point ∈ opened))).mergeSort coordLE

theorem canonicalFrontier_sorted (opened newlyOpened : List Coord) :
    (canonicalFrontier opened newlyOpened).Pairwise
      (fun a b => coordLE a b = true) := by
  exact List.pairwise_mergeSort coordLE_trans coordLE_total _

/-- Sorting makes the full write list independent of input permutation. -/
theorem canonicalFrontier_order_irrelevant (opened : List Coord)
    {first second : List Coord} (hperm : List.Perm first second) :
    canonicalFrontier opened first = canonicalFrontier opened second := by
  apply List.Perm.eq_of_pairwise
    (fun a b _ _ hab hba => coordLE_antisymmetric a b hab hba)
    (canonicalFrontier_sorted opened first) (canonicalFrontier_sorted opened second)
  exact (List.mergeSort_perm _ coordLE).trans
    (((hperm.flatMap_right twoLayerShell).filter _).trans
      (List.mergeSort_perm _ coordLE).symm)

theorem mem_rawFrontier {point q : Coord} {newlyOpened : List Coord}
    (hq : q ∈ newlyOpened) (hp : point ∈ twoLayerShell q) :
    point ∈ rawFrontier newlyOpened := by
  simp only [rawFrontier, List.mem_flatMap]
  exact ⟨q, hq, hp⟩

theorem mem_canonicalFrontier {point q : Coord} {opened newlyOpened : List Coord}
    (hq : q ∈ newlyOpened) (hp : point ∈ twoLayerShell q) (hnot : point ∉ opened) :
    point ∈ canonicalFrontier opened newlyOpened := by
  rw [canonicalFrontier, List.mem_mergeSort, List.mem_filter]
  constructor
  · exact mem_rawFrontier hq hp
  · simp [hnot]

theorem cardinal_neighbours_are_distance_one {point q : Coord}
    (hp : point ∈ cardinalNeighbours q) : manhattan point q = 1 := by
  simp [cardinalNeighbours] at hp
  rcases hp with rfl | rfl | rfl | rfl <;>
    simp [manhattan, natAbs_add_sub_self, natAbs_sub_sub_self,
      Int.sub_self, Int.natAbs_zero, Int.natAbs_one]

theorem two_layer_shell_has_only_layers_one_two {point q : Coord}
    (hp : point ∈ twoLayerShell q) : manhattan point q = 1 ∨ manhattan point q = 2 := by
  simp [twoLayerShell, cardinalNeighbours] at hp
  rcases hp with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl
  all_goals
    simp [manhattan, natAbs_add_sub_self, natAbs_sub_sub_self,
      Int.sub_self, Int.natAbs_zero, Int.natAbs_one, natAbs_two]

inductive CellKind where
  | open | covered | void
  deriving DecidableEq, Repr

def kindAfterAdvance (opened newlyOpened : List Coord) (point : Coord) : CellKind :=
  if point ∈ opened then .open
  else if point ∈ canonicalFrontier opened newlyOpened then .covered
  else .void

/-- Every four-neighbour of a newly opened cell becomes floor+cover, never void. -/
theorem advance_distance_one_not_void {point q : Coord}
    {opened newlyOpened : List Coord} (hq : q ∈ newlyOpened)
    (hp : point ∈ cardinalNeighbours q) (hnot : point ∉ opened) :
    kindAfterAdvance opened newlyOpened point ≠ .void := by
  have hp' : point ∈ twoLayerShell q := by
    simp only [twoLayerShell, List.mem_append]
    exact Or.inl hp
  have hcovered := mem_canonicalFrontier hq hp' hnot
  simp [kindAfterAdvance, hnot, hcovered]

end Diggy
