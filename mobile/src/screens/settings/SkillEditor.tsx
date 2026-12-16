// Writes or edits a skill: its name, when Pi may use it, and its instructions. Other frontmatter (license, metadata)
// and the skill's other files are kept as they were.

import { resource, signal } from "nsh";
import { useApp } from "../../app/context";
import { MAX_DESCRIPTION, parseSkill, validSkillName } from "../../engine/skills";
import { Button, ButtonRow, confirm, Field, Page, Section, Spinner, StatusLine, SwitchRow } from "../../ui";

export function SkillEditor(props: { name?: string }) {
  const { store, nav } = useApp();
  const name = signal(props.name ?? "");
  const description = signal("");
  const body = signal("");
  const modelInvocable = signal(true);
  const userInvocable = signal(true);
  const error = signal<string | null>(null);
  const saving = signal(false);
  const skill = () => store.skills().find((s) => s.name === props.name);

  // An existing skill's fields, read from its SKILL.md once.
  const loaded = resource(async () => {
    if (props.name === undefined) return true;
    const document = parseSkill(await store.skillSource(props.name));
    description.set(document?.fields.description ?? "");
    body.set(document?.body ?? "");
    modelInvocable.set(skill()?.modelInvocable ?? true);
    userInvocable.set(skill()?.userInvocable ?? true);
    return true;
  });

  const nameError = () => (name() === "" || validSkillName(name()) ? null : "Lowercase letters, digits and single hyphens, like “trip-planner”.");
  const descriptionError = () => ([...description()].length > MAX_DESCRIPTION ? `At most ${MAX_DESCRIPTION} characters.` : null);
  const ready = () => name() !== "" && nameError() === null && description().trim() !== "" && descriptionError() === null;

  const save = async () => {
    saving.set(true);
    error.set(null);
    try {
      await store.saveSkill(
        { name: name(), description: description(), modelInvocable: modelInvocable(), userInvocable: userInvocable(), body: body() },
        props.name,
      );
      nav.pop();
    } catch (e) {
      error.set(e instanceof Error ? e.message : String(e));
    } finally {
      saving.set(false);
    }
  };

  const remove = async () => {
    if (!(await confirm({ title: `Delete ${props.name}?`, description: "Its files are deleted from this device.", action: "Delete", destructive: true }))) return;
    await store.removeSkill(props.name!);
    nav.pop();
  };

  return (
    <Page title={props.name ?? "New skill"} nav={nav} scroll testID="skill-editor">
      <If when={loaded()} else={<Spinner label="Loading" />}>
        <Field label="Name" value={name()} onChange={name.set} kind="url" placeholder="trip-planner" error={nameError()} testID="skill-name" />
        <Field
          label="Description"
          value={description()}
          onChange={description.set}
          multiline
          rows={3}
          placeholder="Plans trips: flights, trains and where to stay. Use when the user asks to plan travel."
          help="What it does and when to use it: Pi decides from this alone."
          error={descriptionError()}
          testID="skill-description"
        />
        <Field label="Instructions" value={body()} onChange={body.set} multiline rows={12} monospace placeholder="# Steps" testID="skill-body" />
        <Section>
          <SwitchRow title="Pi may use it on its own" checked={modelInvocable()} onChange={modelInvocable.set} testID="skill-model" />
          <SwitchRow title="In the / menu" checked={userInvocable()} onChange={userInvocable.set} testID="skill-user" />
        </Section>
        <If when={skill()?.files.length}>
          <Section title="Files" footer="Pi can read these. Scripts don't run.">
            <Each of={skill()?.files ?? []}>{(file) => <StatusLine icon="file-text" tone="muted" text={file()} />}</Each>
          </Section>
        </If>
        <If when={skill()?.warnings.length}>
          <Each of={skill()?.warnings ?? []}>{(warning) => <StatusLine icon="info" tone="warning" text={warning()} />}</Each>
        </If>
        <If when={error()}>{(message) => <StatusLine icon="circle-alert" tone="destructive" text={message()} />}</If>
        <ButtonRow>
          <If when={props.name}>
            <Button label="Delete" variant="danger" onPress={() => void remove()} testID="delete-skill" />
          </If>
          <Button label="Save" icon="check" disabled={!ready()} loading={saving()} onPress={() => void save()} testID="save-skill" />
        </ButtonRow>
      </If>
    </Page>
  );
}
