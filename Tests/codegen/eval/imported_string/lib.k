// An eval string binding that another file imports: use.k imports this.
pub eval NAME = "kairo"

pub class Tag {
    pub var label: string
    eval fn Tag(self, label: string) {
        self.label = label
    }
}

pub eval TAG = Tag("tag")
