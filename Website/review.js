// The same consent dialog, validation and receipts are used by the app and the web editor.
const submit = document.createElement('button');
submit.textContent = 'Submit for review';
submit.id = 'submitCamera';
submit.onclick = () => {
  if (blocked()) return;
  document.querySelector('#handoff').close();
  window.requestReview(model);
};
document.getElementById('sendTools').append(submit);
