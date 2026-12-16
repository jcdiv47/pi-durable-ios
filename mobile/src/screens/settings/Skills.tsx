// Settings › Skills: instructions and reference files in the SKILL.md format. Pi reads one when it needs it, or the
// user runs it with "/" in the composer. Scripts are kept but never run.

import { Picker, signal } from "nsh";
import { useApp } from "../../app/context";
import { Badge, Button, ButtonRow, Empty, Page, Row, Section, StatusLine } from "../../ui";

export function Skills() {
  const { store, nav } = useApp();
  const error = signal<string | null>(null);

  const importFile = async () => {
    error.set(null);
    const [picked] = await Picker.pickFiles({ filters: [{ name: "Skill", extensions: ["md"] }], maxSize: 1024 * 1024 });
    if (picked === undefined) return;
    if (picked.file === null) {
      error.set(`${picked.name} is over 1 MB.`);
      return;
    }
    try {
      const skill = await store.importSkill(await picked.file.text());
      nav.push({ page: "skill", name: skill.name });
    } catch (e) {
      error.set(e instanceof Error ? e.message : String(e));
    }
  };

  return (
    <Page title="Skills" nav={nav} scroll testID="skills-page">
      <If
        when={store.skills().length > 0}
        else={<Empty icon="sparkles" title="No skills" detail="A skill teaches Pi a task: write one, or import a SKILL.md." />}
      >
        <Section footer="Pi lists each skill's name and description in every conversation, and reads the rest when it needs it.">
          <Each of={store.skills()} key={(skill) => skill.name}>
            {(skill) => (
              <Row
                title={skill().name}
                detail={skill().description}
                trailing={
                  <If when={!skill().modelInvocable}>
                    <Badge label="/ only" tone="neutral" />
                  </If>
                }
                navigates
                onPress={() => nav.push({ page: "skill", name: skill().name })}
                testID={`skill-${skill().name}`}
              />
            )}
          </Each>
        </Section>
      </If>
      <If when={error()}>{(message) => <StatusLine icon="circle-alert" tone="destructive" text={message()} />}</If>
      <ButtonRow>
        <Button label="Import SKILL.md" icon="file-text" variant="secondary" onPress={() => void importFile()} testID="import-skill" />
        <Button label="New skill" icon="plus" onPress={() => nav.push({ page: "skill" })} testID="new-skill" />
      </ButtonRow>
    </Page>
  );
}
